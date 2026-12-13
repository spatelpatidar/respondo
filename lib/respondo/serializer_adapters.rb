# frozen_string_literal: true

module Respondo
  # Unwraps JSON:API documents so the response `data` key is the resource itself.
  #
  # jsonapi-serializer / fast_jsonapi return a JSON:API *document*:
  #
  #   { data: { id: "3", type: :movie, attributes: { name: "x" }, relationships: { ... } },
  #     links: { ... }, included: [ ... ] }
  #
  # Respondo always unwraps it, so the response is:
  #
  #   "data": { "id": "3", "type": "movie", "attributes": { ... }, "relationships": { ... } }
  #   "meta": { "links": { ... }, "included": [ ... ], ... }   # document extras move into meta
  #
  # A collection document gives `data` as an Array of resource objects.
  #
  # Rules
  # * Only objects that really look like a JSON:API document are touched: a Hash whose keys are
  #   all from data/links/included/meta/jsonapi, with `data` being nil, a resource, or an Array
  #   of resources ({ id:, type: } hashes). Everything else passes through unchanged.
  # * Resource ids and types are made strings (JSON:API requires string ids).
  # * A document at the top level of `data:` also lifts `links`, `included` and the document's
  #   own `meta` into the response meta.
  # * A document nested inside a bigger hash (e.g. { token: "..", user: <document> }) is
  #   unwrapped in place; its links / included are dropped because there is nowhere to put them.
  # * Resource objects are never walked into, so their `relationships` ({ data: { id:, type: } })
  #   are kept exactly as the serializer produced them.
  module SerializerAdapters
    module_function

    DOCUMENT_KEYS = %i[data links included meta jsonapi].freeze

    # @param serialized [Object] output of Respondo::Serializer.call
    # @return [Array(Object, Hash)] the data to render, and meta pairs lifted out of the document
    def apply(serialized)
      if jsonapi_document?(serialized)
        [normalize_data(fetch(serialized, :data)), lifted_meta(serialized)]
      else
        [unwrap_nested(serialized), {}]
      end
    end

    # True for { data: nil | resource | [resource, ...], links:, included:, meta:, jsonapi: }
    def jsonapi_document?(object)
      return false unless object.is_a?(Hash) && !object.empty?
      return false unless object.keys.all? { |key| key.respond_to?(:to_sym) && DOCUMENT_KEYS.include?(key.to_sym) }
      return false unless key?(object, :data)

      data = fetch(object, :data)
      data.nil? || resource?(data) || (data.is_a?(Array) && data.all? { |item| resource?(item) })
    end

    def resource?(object)
      object.is_a?(Hash) && key?(object, :id) && key?(object, :type)
    end

    def normalize_data(data)
      case data
      when Array then data.map { |resource| normalize_resource(resource) }
      when Hash  then normalize_resource(data)
      else data
      end
    end

    # Keeps the resource object as is; only id and type are made strings.
    def normalize_resource(resource)
      return resource unless resource?(resource)

      id_key   = resource.key?(:id) ? :id : "id"
      type_key = resource.key?(:type) ? :type : "type"
      id       = fetch(resource, :id)

      resource.merge(id_key => id.nil? ? nil : id.to_s, type_key => fetch(resource, :type).to_s)
    end

    def lifted_meta(document)
      lifted = {}

      links = fetch(document, :links)
      lifted[:links] = links if links.is_a?(Hash) && !links.empty?

      included = fetch(document, :included)
      lifted[:included] = normalize_data(included) if included.is_a?(Array) && !included.empty?

      document_meta = fetch(document, :meta)
      document_meta = document_meta.each_with_object({}) { |(k, v), memo| memo[k.to_sym] = v } if document_meta.is_a?(Hash)

      (document_meta.is_a?(Hash) ? document_meta : {}).merge(lifted)
    end

    # Walks a Hash/Array and unwraps any nested JSON:API document in place.
    def unwrap_nested(object)
      case object
      when Hash
        return normalize_data(fetch(object, :data)) if jsonapi_document?(object)
        # A resource-shaped hash outside a document is a leaf, returned untouched: its relationships
        # ({ data: { id:, type: } }) look like a document and must not be unwrapped, and an ordinary
        # hash that merely has id / type keys must not have its values changed.
        return object if resource?(object)

        object.transform_values { |value| unwrap_nested(value) }
      when Array
        object.map { |item| unwrap_nested(item) }
      else
        object
      end
    end

    # Symbol-or-String key access (data may come from `serializable_hash` or a parsed JSON body).
    def key?(hash, key)
      hash.key?(key) || hash.key?(key.to_s)
    end

    def fetch(hash, key)
      hash.key?(key) ? hash[key] : hash[key.to_s]
    end
  end
end
