# frozen_string_literal: true

module Respondo
  # Builds a JSON:API resource object from an ActiveRecord model passed as `data:` without a
  # serializer, so a raw model comes out in the same shape as jsonapi-serializer output:
  #
  #   { id: "3", type: "movie",
  #     attributes: { "name" => "test movie", "year" => nil },
  #     relationships: { owner:  { data: { id: "3", type: "user" } },
  #                      actors: { data: [{ id: "1", type: "actor" }] } } }
  #
  # * `type` is the model name (Movie -> "movie", Admin::User -> "admin_user"); `id` is a string.
  # * attributes come from `record.as_json`, so a model's own `serializable_hash` / `as_json`
  #   overrides still apply. The primary key and belongs_to foreign keys are not repeated there.
  # * belongs_to relationships are built from the foreign key, so they never run a query.
  # * has_many / has_one / has_and_belongs_to_many relationships are only included when the
  #   association is already loaded (`Movie.includes(:actors)`). That keeps this free of N+1
  #   queries; load what you want to expose.
  # * If a model exposes columns you do not want to send, use a serializer (jsonapi-serializer,
  #   etc.) and pass its `serializable_hash`; this builder is the zero-config fallback.
  module JsonapiResource
    module_function

    # True for a real ActiveRecord model (it can describe its own associations); anything else
    # (a test double, a plain object) keeps the plain #as_json behaviour.
    def supported?(record)
      klass = record.class
      klass.respond_to?(:reflect_on_all_associations) &&
        klass.respond_to?(:model_name) &&
        klass.respond_to?(:primary_key)
    end

    # @param record [ActiveRecord::Base]
    # @return [Hash] { id:, type:, attributes:, relationships: (omitted when empty) }
    def call(record)
      attributes = record.as_json
      attributes = {} unless attributes.is_a?(Hash)
      attributes = attributes.dup

      Array(record.class.primary_key).each { |key| attributes.delete(key.to_s) }

      relationships = build_relationships(record, attributes)

      resource = { id: identifier(record.id), type: type_name(record.class), attributes: attributes }
      resource[:relationships] = relationships unless relationships.empty?
      resource
    end

    def build_relationships(record, attributes)
      record.class.reflect_on_all_associations.each_with_object({}) do |reflection, result|
        name = reflection.name

        case reflection.macro
        when :belongs_to
          foreign_key = reflection.foreign_key.to_s
          attributes.delete(foreign_key)
          attributes.delete(reflection.foreign_type.to_s) if reflection.polymorphic?
          result[name] = { data: belongs_to_linkage(record, reflection, foreign_key) }
        when :has_many, :has_one, :has_and_belongs_to_many
          association = record.association(name)
          next unless association.loaded?

          result[name] = { data: has_linkage(association.target, reflection) }
        end
      end
    end

    def belongs_to_linkage(record, reflection, foreign_key)
      id = record[foreign_key]
      return nil if id.nil?

      type =
        if reflection.polymorphic?
          raw = record[reflection.foreign_type.to_s].to_s
          raw.empty? ? nil : raw.underscore.tr("/", "_")
        else
          type_name(reflection.klass)
        end

      { id: identifier(id), type: type }
    end

    def has_linkage(target, reflection)
      if reflection.collection?
        Array(target).map { |item| resource_identifier(item) }
      else
        target.nil? ? nil : resource_identifier(target)
      end
    end

    def resource_identifier(record)
      { id: identifier(record.id), type: type_name(record.class) }
    end

    # JSON:API ids are strings.
    def identifier(id)
      id.nil? ? nil : Array(id).join("-")
    end

    def type_name(klass)
      klass.respond_to?(:model_name) ? klass.model_name.singular : klass.name.to_s.underscore.tr("/", "_")
    end
  end
end
