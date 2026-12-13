# frozen_string_literal: true

require "spec_helper"

# JSON:API documents (jsonapi-serializer / fast_jsonapi `serializable_hash`) are always unwrapped,
# so the response `data` is the resource object itself.
RSpec.describe Respondo::SerializerAdapters do
  def build(data:, **opts)
    Respondo::ResponseBuilder.new(success: true, data: data, **opts).build
  end

  let(:movie_resource) do
    {
      id: 3, type: :movie,
      attributes: { name: "test movie", year: nil },
      relationships: {
        actors: { data: [{ id: "1", type: :actor }, { id: "2", type: :actor }] },
        owner: { data: { id: "3", type: :user } }
      }
    }
  end

  let(:one_doc) do
    { data: movie_resource,
      links: { self: "/movies/3" },
      included: [{ id: "3", type: :user, attributes: { name: "Ann" } }] }
  end

  let(:many_doc) do
    {
      data: [
        { id: "61", type: :post, attributes: { user_id: 7, title: "A" }, relationships: { user: { data: { id: "7", type: :user } } } },
        { id: "60", type: :post, attributes: { user_id: 7, title: "B" }, relationships: { user: { data: { id: "7", type: :user } } } }
      ],
      links: { self: "http://x/posts?page=1", next: "http://x/posts?page=2" },
      included: [{ id: "7", type: :user, attributes: { name: "Frank" } }]
    }
  end

  describe "a single resource document" do
    it "unwraps data.data and keeps type, attributes and relationships" do
      expect(build(data: one_doc)[:data]).to eq(
        id: "3", type: "movie",
        attributes: { name: "test movie", year: nil },
        relationships: {
          actors: { data: [{ id: "1", type: :actor }, { id: "2", type: :actor }] },
          owner: { data: { id: "3", type: :user } }
        }
      )
    end

    it "keeps the Respondo envelope" do
      result = build(data: one_doc, message: "Movie fetched")
      expect(result.keys).to eq(%i[success message data meta])
      expect(result[:message]).to eq("Movie fetched")
    end

    it "lifts links and included into meta" do
      meta = build(data: one_doc)[:meta]

      expect(meta[:links]).to eq(self: "/movies/3")
      expect(meta[:included]).to eq([{ id: "3", type: "user", attributes: { name: "Ann" } }])
    end

    it "lifts the document's own meta into the response meta" do
      result = build(data: one_doc.merge(meta: { total: 1 }))
      expect(result[:meta][:total]).to eq(1)
    end

    it "makes ids and types strings" do
      data = build(data: { data: { id: 9, type: :movie, attributes: {} } })[:data]
      expect(data).to include(id: "9", type: "movie")
    end

    it "handles a nil resource" do
      expect(build(data: { data: nil })[:data]).to be_nil
    end

    it "handles a serializer instance" do
      serializer = Class.new do
        def initialize(doc)
          @doc = doc
        end

        def serializable_hash(*)
          @doc
        end
      end.new(one_doc)

      expect(build(data: serializer)[:data]).to include(id: "3", type: "movie")
    end

    it "handles string-keyed documents (parsed JSON)" do
      doc = { "data" => { "id" => 9, "type" => "movie", "attributes" => { "name" => "x" } } }
      expect(build(data: doc)[:data]).to eq("id" => "9", "type" => "movie", "attributes" => { "name" => "x" })
    end
  end

  describe "a collection document" do
    it "returns an Array of resource objects and lifts links / included into meta" do
      result = build(data: many_doc, pagination: { current_page: 1 })

      expect(result[:data].map { |r| r[:id] }).to eq(%w[61 60])
      expect(result[:data]).to all(include(:type, :attributes, :relationships))
      expect(result[:data].first[:attributes]).to eq(user_id: 7, title: "A")
      expect(result[:meta][:links][:next]).to eq("http://x/posts?page=2")
      expect(result[:meta][:included]).to eq([{ id: "7", type: "user", attributes: { name: "Frank" } }])
      expect(result[:meta][:pagination]).to eq(current_page: 1)
    end

    it "handles an empty collection" do
      expect(build(data: { data: [], links: { self: "x" } })[:data]).to eq([])
    end

    it "lets caller meta override lifted meta but never request_id / timestamp" do
      result = build(data: many_doc, meta: { links: "mine", timestamp: "SPOOFED" })
      expect(result[:meta][:links]).to eq("mine")
      expect(result[:meta][:timestamp]).not_to eq("SPOOFED")
    end

    it "still enforces max_collection_size" do
      Respondo.config.max_collection_size = 1
      expect { build(data: many_doc) }.to raise_error(Respondo::CollectionTooLargeError)
    end
  end

  describe "documents nested in other data" do
    it "unwraps a document nested inside a larger hash" do
      data = build(data: { token: "abc", movie: one_doc })[:data]

      expect(data[:token]).to eq("abc")
      expect(data[:movie]).to include(id: "3", type: "movie")
      expect(data[:movie][:relationships][:owner]).to eq(data: { id: "3", type: :user })
    end

    it "does not unwrap the relationships of a resource object" do
      data = build(data: { movie: movie_resource })[:data]
      expect(data[:movie][:relationships][:owner]).to eq(data: { id: "3", type: :user })
    end
  end

  describe "things that are not JSON:API documents" do
    it "pass through unchanged" do
      expect(build(data: { a: 1, nested: { ok: true } })[:data]).to eq(a: 1, nested: { ok: true })
      expect(build(data: { data: "text" })[:data]).to eq(data: "text")
      expect(build(data: { data: { id: 1, type: "x" }, other: 1 })[:data]).to eq(data: { id: 1, type: "x" }, other: 1)
      expect(build(data: [1, "two"])[:data]).to eq([1, "two"])
      expect(build(data: nil)[:data]).to be_nil
    end

    it "leaves a plain hash that merely has id and type keys untouched" do
      expect(build(data: { id: 5, type: "admin", name: "x" })[:data]).to eq(id: 5, type: "admin", name: "x")
      expect(build(data: [{ id: 5, type: "admin" }])[:data]).to eq([{ id: 5, type: "admin" }])
    end

    it "does not touch error responses" do
      result = Respondo::ResponseBuilder.new(success: false, message: "bad", errors: { title: ["blank"] }).build
      expect(result[:data]).to be_nil
      expect(result[:errors]).to eq(title: ["blank"])
    end
  end

  it "camelizes keys of the unwrapped output when camelize_keys is on" do
    Respondo.config.camelize_keys = true
    expect(build(data: many_doc)[:data].first[:attributes].keys).to eq(%i[userId title])
  end
end
