# Excerpt from app/presenters/application_presenter.rb (Piccolo). Shared for portfolio review; see NOTICE.md.

class ApplicationPresenter
  include Rails.application.routes.url_helpers
  include BatchesHelper

  # CLASS ATTRIBUTES

  class_attribute :resource_icon, default: ''
  class_attribute :resource_description, default: nil
  class_attribute :name_alias, default: nil
  class_attribute :csv_link, default: false
  class_attribute :commentable, default: false
  class_attribute :show_index_link, default: true
  class_attribute :skip_new_link, default: false
  class_attribute :skip_edit_link, default: false
  class_attribute :skip_delete_button, default: false
  class_attribute :sorters, default: []
  class_attribute :filters, default: []
  class_attribute :extra_filters, default: []
  class_attribute :sections, default: []

  def self.model_class_name
    to_s.chomp('Presenter')
  end

  def self.model_class
    model_class_name.constantize
  end

  # SECTIONS
  def self.section(name, &block)
    section = Section.new(self, name, &block)
    self.sections = sections | [section]
  end

  # Read-only change history for Versionable models. Call it after the other tab sections so it's the last tab.
  def self.history_tab
    section :history_tab do |t|
      t.field :version_history, :version_history, label: "Change history"
    end
  end

  # FILTER AND SORT

  def self.filter_input(scope_name, input_partial = :text, options_for_partial = {})
    if model_class.respond_to? scope_name
      self.filters = filters | [FilterField.new(scope_name, input_partial, **options_for_partial)]
    else
      raise "#{model_class} has no class method '#{scope_name}'"
    end
  end

  def self.extra_filter_input(scope_name, input_partial = :text, options_for_partial = {})
    raise "#{model_class} has no class method '#{scope_name}'" unless model_class.respond_to? scope_name

    self.extra_filters = extra_filters | [FilterField.new(scope_name, input_partial, **options_for_partial)]
  end

  def self.sorter(scope_name)
    self.sorters = sorters | [scope_name]
  end

  def show_filters?
    !(@sorters.empty? && @filters.empty?)
  end

  # INPUT FIELDS

  class_attribute :input_fields, default: []
  def self.input_field(attribute_name, **options)
    self.input_fields = self.input_fields | [InputField.new(attribute_name, **options)]
  end

  def self.association_field(attribute_name, **options)
    field = InputField.new(attribute_name, **options)
    field.association = true
    self.input_fields = input_fields | [field]
  end

  class_attribute :nested_resources, default: []
  def self.nested_resource(attribute_name, **options, &block)
    self.nested_resources = nested_resources | [NestedResource.new(attribute_name, **options, &block)]
  end

  # INITIALIZATION

  def initialize(**options)
    @exclude_fields          = options[:exclude_fields] || []
    @only_fields             = options[:only_fields]
    @resource_icon           = self.class.resource_icon
    @name_alias              = self.class.name_alias
    @resource_description    = self.class.resource_description
    @csv_link                = self.class.csv_link
    @commentable             = self.class.commentable
    @show_index_link         = self.class.show_index_link
    @skip_new_link           = self.class.skip_new_link
    @skip_edit_link          = self.class.skip_edit_link
    @skip_delete_button      = self.class.skip_delete_button

    @filters                 = self.class.filters
    @extra_filters           = self.class.extra_filters
    @sorters                 = self.class.sorters

    @sections                = self.class.sections
    @input_fields            = self.class.input_fields

    @nested_resources        = self.class.nested_resources
    @additional_links        = {}
  end

  # @param record_or_table_name [String, ApplicationRecord]
  def self.for_presenter(record_or_table_name, **options)
    if record_or_table_name.is_a?(String)
      "#{record_or_table_name.singularize.classify}Presenter".safe_constantize&.new(**options) || self.new(**options)
    else
      "#{record_or_table_name.class.name}Presenter".safe_constantize&.new(**options) || self.new(**options)
    end
  end

  # INSTANCE GETTERS

  attr_reader :resource_icon,
              :filters,
              :extra_filters,
              :sorters,
              :input_fields,
              :nested_resources,
              :additional_links,
              :exclude_fields,
              :name_alias

  # Boolean instance getters
  %i[
    csv_link
    commentable
    show_index_link
    skip_new_link
    skip_edit_link
    skip_delete_button
  ].each do |attr_name|
    define_method "#{attr_name}?" do
      instance_variable_get("@#{attr_name}")
    end
  end

  def common_name
    @name_alias || self.class.model_class_name.pluralize
  end

  def resource_name
    self.class.model_class_name.pluralize
  end

  def section(section_name)
    @sections.find { |section| section.name == section_name }
  end

  def tab_sections
    @sections.select { |section| section.name.to_s.end_with?('tab') }
  end

  def tab_section(name)
    tab_sections.find { |section| section.name.to_s == name.to_s }
  end

  # get one of the primary (shown by default) filter fields
  def primary_filter_field(scope_name)
    @filters.find { |filter| filter.scope_name.to_s == scope_name.to_s }
  end

  # get one of the extra (hidden by default) filter fields
  def extra_filter_field(scope_name)
    @extra_filters.find { |extra_filter| extra_filter.scope_name.to_s == scope_name.to_s }
  end

  # Finds filter field from all filters. Accepts a string too)
  # @param scope_name [String, Symbol]
  # @return [ApplicationPresenter::FilterField, nil]
  def filter_field(scope_name)
    (@filters + @extra_filters).find { |filter| filter.scope_name.to_s == scope_name.to_s }
  end
end
