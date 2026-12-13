# frozen_string_literal: true

require "spec_helper"

# A raw ActiveRecord model passed as data: (no serializer) is rendered as a JSON:API resource.
# Minimal stand-ins for ActiveRecord so these specs do not need a database.
module JsonapiResourceSpec
  Reflection = Struct.new(:name, :macro, :foreign_key, :foreign_type, :klass, :polymorphic, :collection) do
    def polymorphic?
      polymorphic
    end

    def collection?
      collection
    end
  end

  FakeAssociation = Struct.new(:loaded, :target) do
    def loaded?
      loaded
    end
  end
end

RSpec.describe Respondo::JsonapiResource do
  def build(data:, **opts)
    Respondo::ResponseBuilder.new(success: true, data: data, **opts).build
  end

  before do
    stub_const("ActiveRecord", Module.new)
    stub_const("ActiveRecord::Base", Class.new)
    stub_const("ActiveRecord::Relation", Class.new(Array))

    stub_const("Actor", Class.new(ActiveRecord::Base) do
      def self.primary_key
        "id"
      end

      def self.model_name
        Struct.new(:singular).new("actor")
      end

      def self.reflect_on_all_associations
        []
      end

      attr_reader :id

      def initialize(id)
        @id = id
      end
    end)

    stub_const("User", Class.new(ActiveRecord::Base) do
      def self.model_name
        Struct.new(:singular).new("user")
      end
    end)

    stub_const("Movie", Class.new(ActiveRecord::Base) do
      def self.primary_key
        "id"
      end

      def self.model_name
        Struct.new(:singular).new("movie")
      end

      def self.reflect_on_all_associations
        [
          JsonapiResourceSpec::Reflection.new(:owner, :belongs_to, "owner_id", nil, User, false, false),
          JsonapiResourceSpec::Reflection.new(:actors, :has_many, nil, nil, Actor, false, true)
        ]
      end

      def initialize(attrs, actors: nil)
        @attrs = attrs
        @actors = actors
      end

      def id
        @attrs["id"]
      end

      def [](key)
        @attrs[key.to_s]
      end

      def as_json(*)
        @attrs.dup
      end

      def association(_name)
        JsonapiResourceSpec::FakeAssociation.new(!@actors.nil?, @actors)
      end
    end)
  end

  let(:movie) do
    Movie.new({ "id" => 3, "name" => "test movie", "year" => nil, "owner_id" => 3 },
              actors: [Actor.new(1), Actor.new(2)])
  end

  it "renders id as a string and type from the model name" do
    data = build(data: movie)[:data]

    expect(data[:id]).to eq("3")
    expect(data[:type]).to eq("movie")
    expect(data[:attributes]).to eq("name" => "test movie", "year" => nil)
  end

  it "builds relationships (belongs_to from the foreign key, loaded has_many)" do
    expect(build(data: movie)[:data][:relationships]).to eq(
      owner: { data: { id: "3", type: "user" } },
      actors: { data: [{ id: "1", type: "actor" }, { id: "2", type: "actor" }] }
    )
  end

  it "does not repeat the primary key or foreign key in attributes" do
    expect(build(data: movie)[:data][:attributes].keys).to eq(%w[name year])
  end

  it "omits has_many relationships that are not loaded (no extra queries)" do
    unloaded = Movie.new({ "id" => 4, "name" => "x", "year" => 2000, "owner_id" => 3 })
    expect(build(data: unloaded)[:data][:relationships].keys).to eq([:owner])
  end

  it "uses nil linkage for a missing belongs_to" do
    orphan = Movie.new({ "id" => 5, "name" => "x", "year" => nil, "owner_id" => nil })
    expect(build(data: orphan)[:data][:relationships][:owner]).to eq(data: nil)
  end

  it "renders a relation as an Array of resources" do
    data = build(data: ActiveRecord::Relation.new([movie]))[:data]

    expect(data).to be_an(Array)
    expect(data.first).to include(id: "3", type: "movie")
  end

  it "still honours strict_serialization for raw models" do
    Respondo.config.strict_serialization = true
    expect { build(data: movie) }.to raise_error(Respondo::UnsafeSerializationError)
  end

  it "is skipped when a custom config.serializer is set" do
    Respondo.config.serializer = ->(record) { { custom: record.id } }
    expect(build(data: movie)[:data]).to eq(custom: 3)
  end

  describe ".supported?" do
    it "is true for an ActiveRecord-like model class" do
      expect(described_class.supported?(movie)).to be(true)
    end

    it "is false for plain objects, so they keep #as_json" do
      expect(described_class.supported?(Object.new)).to be(false)
      expect(described_class.supported?(double("Record", as_json: {}))).to be(false)
    end
  end
end
