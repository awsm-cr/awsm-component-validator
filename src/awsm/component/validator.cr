require "awsm-component-ast"

# WebAssembly Component Model validation utilities.
#
# Provides semantic validation for parsed WebAssembly Component Model ASTs
# (`ComponentAST::Component`), verifying index bounds, naming uniqueness,
# resource type references, and structural invariants across component sections.
#
# ```
# require "awsm-component-validator"
#
# component = Awsm::Component::ComponentAST::Component.new
# validator = Awsm::Component::Validator.new(component)
# validator.validate # => true
# ```
module Awsm::Component
  # Validator for WebAssembly Component Model ASTs.
  #
  # Ensures parsed components are well-formed according to the Component Model specification.
  # Validation checks include:
  # - Index bounds checking (all indices reference valid items)
  # - Type compatibility and resource type verification
  # - No duplicate names in exports, function parameters, instantiation arguments, or inline exports
  # - Proper resource type destructor and canonical operation references
  # - Valid alias targets and start section function references
  #
  # ## Validation Process
  #
  # The validator performs multiple passes over the component structure:
  # 1. **Type validation**: Ensure function and resource type definitions are well-formed
  # 2. **Import validation**: Check import descriptors reference valid types
  # 3. **Export validation**: Check for duplicate names and valid item indices
  # 4. **Instance validation**: Verify component indices and duplicate argument/export names
  # 5. **Alias validation**: Verify outer alias counts and instance export targets
  # 6. **Canonical validation**: Check lift, lower, and resource operations
  # 7. **Start validation**: Verify the start section references a valid canonical function
  #
  # ## Usage
  #
  # ```
  # component = Awsm::Component::ComponentAST::Component.new
  # validator = Awsm::Component::Validator.new(component)
  # if validator.validate
  #   puts "Component is valid"
  # else
  #   validator.errors.each { |err| puts "Error: #{err}" }
  # end
  # ```
  #
  # ## Error Reporting
  #
  # Validation errors are accumulated in the `#errors` array. Each error
  # includes context about where the validation failed (e.g., `"Type 3: ..."`).
  class Validator
    @component : ComponentAST::Component
    @errors : Array(String)

    # Creates a new validator for the given WebAssembly component AST.
    #
    # Initializes an empty error list. Call `#validate` to execute all
    # validation checks against `component`.
    #
    # Parameters:
    # - `component`: The `ComponentAST::Component` instance to validate.
    def initialize(@component : ComponentAST::Component)
      @errors = [] of String
    end

    # Validates the component against WebAssembly Component Model rules.
    #
    # Clears any previously recorded errors, runs all validation passes
    # (types, imports, exports, instances, aliases, canonicals, and start
    # section), and records descriptive messages in `#errors` for any
    # violations found.
    #
    # Returns `true` if the component is valid (no errors recorded), or
    # `false` if one or more validation errors were detected.
    #
    # ```
    # validator = Awsm::Component::Validator.new(component)
    # unless validator.validate
    #   STDERR.puts validator.errors.join("\n")
    # end
    # ```
    def validate : Bool
      @errors.clear

      validate_types
      validate_imports
      validate_exports
      validate_instances
      validate_aliases
      validate_canonicals
      validate_start

      @errors.empty?
    end

    # Returns the list of validation error messages collected during the most
    # recent `#validate` call.
    #
    # Each entry describes a specific validation failure along with its
    # section and index or name context (for example,
    # `"Export 'test': Invalid type index 0"`).
    #
    # Returns an `Array(String)` of error messages, or an empty array if
    # `#validate` has not been called or succeeded with no errors.
    def errors : Array(String)
      @errors
    end

    # Validate type section
    private def validate_types
      @component.types.each_with_index do |type, index|
        case type.definition
        when ComponentAST::FunctionType
          validate_function_type(type.definition.as(ComponentAST::FunctionType), index)
        when ComponentAST::ResourceType
          validate_resource_type(type.definition.as(ComponentAST::ResourceType), index)
        end
      end
    end

    # Validate function type
    private def validate_function_type(func_type : ComponentAST::FunctionType, index : Int32)
      # Check for duplicate parameter names
      param_names = Set(String).new
      func_type.params.each do |param|
        if param_names.includes?(param.name)
          @errors << "Type #{index}: Duplicate parameter name '#{param.name}'"
        end
        param_names.add(param.name)
      end
    end

    # Validate resource type
    private def validate_resource_type(resource_type : ComponentAST::ResourceType, index : Int32)
      # If destructor is specified, validate it's a valid function index
      if dtor = resource_type.dtor
        if dtor >= @component.canonicals.size
          @errors << "Type #{index}: Invalid destructor index #{dtor}"
        end
      end
    end

    # Validate imports
    private def validate_imports
      @component.imports.each_with_index do |import, index|
        validate_import_descriptor(import.descriptor, import.name, index)
      end
    end

    # Validate import descriptor
    private def validate_import_descriptor(descriptor : ComponentAST::ImportDescriptor, name : String, index : Int32)
      case descriptor
      when ComponentAST::ImportFunc
        validate_type_index(descriptor.type_index, "Import '#{name}'")
      when ComponentAST::ImportValue
        validate_type_index(descriptor.type_index, "Import '#{name}'")
      when ComponentAST::ImportComponent
        validate_type_index(descriptor.type_index, "Import '#{name}'")
      when ComponentAST::ImportInstance
        validate_type_index(descriptor.type_index, "Import '#{name}'")
      when ComponentAST::ImportCoreModule
        validate_type_index(descriptor.type_index, "Import '#{name}'")
      end
    end

    # Validate exports
    private def validate_exports
      # Check for duplicate export names
      export_names = Set(String).new
      @component.exports.each do |export|
        if export_names.includes?(export.name)
          @errors << "Duplicate export name '#{export.name}'"
        end
        export_names.add(export.name)

        validate_export_descriptor(export.descriptor, export.name)
      end
    end

    # Validate export descriptor
    private def validate_export_descriptor(descriptor : ComponentAST::ExportDescriptor, name : String)
      case descriptor
      when ComponentAST::ExportFunc
        validate_canonical_index(descriptor.index, "Export '#{name}'")
      when ComponentAST::ExportValue
        # Value exports not yet implemented
      when ComponentAST::ExportType
        validate_type_index(descriptor.index, "Export '#{name}'")
      when ComponentAST::ExportComponent
        validate_component_index(descriptor.index, "Export '#{name}'")
      when ComponentAST::ExportInstance
        validate_instance_index(descriptor.index, "Export '#{name}'")
      when ComponentAST::ExportCoreModule
        validate_core_module_index(descriptor.index, "Export '#{name}'")
      end
    end

    # Validate instances
    private def validate_instances
      @component.instances.each_with_index do |instance, index|
        case instance.instantiation
        when ComponentAST::ComponentInstantiation
          comp_inst = instance.instantiation.as(ComponentAST::ComponentInstantiation)
          validate_component_index(comp_inst.component_index, "Instance #{index}")

          # Check for duplicate argument names
          arg_names = Set(String).new
          comp_inst.args.each do |arg|
            if arg_names.includes?(arg.name)
              @errors << "Instance #{index}: Duplicate argument name '#{arg.name}'"
            end
            arg_names.add(arg.name)
          end
        when ComponentAST::ExportInstantiation
          export_inst = instance.instantiation.as(ComponentAST::ExportInstantiation)

          # Check for duplicate export names
          export_names = Set(String).new
          export_inst.exports.each do |export|
            if export_names.includes?(export.name)
              @errors << "Instance #{index}: Duplicate inline export name '#{export.name}'"
            end
            export_names.add(export.name)
          end
        end
      end
    end

    # Validate aliases
    private def validate_aliases
      @component.aliases.each_with_index do |alias_entry, index|
        case alias_entry.target
        when ComponentAST::OuterAlias
          outer = alias_entry.target.as(ComponentAST::OuterAlias)
          if outer.outer_count == 0
            @errors << "Alias #{index}: Outer count must be at least 1"
          end
        when ComponentAST::InstanceExportAlias
          inst_alias = alias_entry.target.as(ComponentAST::InstanceExportAlias)
          validate_instance_index(inst_alias.instance_index, "Alias #{index}")
        end
      end
    end

    # Validate canonical functions
    private def validate_canonicals
      @component.canonicals.each_with_index do |canonical, index|
        case canonical.definition
        when ComponentAST::CanonicalLift
          lift = canonical.definition.as(ComponentAST::CanonicalLift)
          validate_type_index(lift.type_index, "Canonical #{index}")
        when ComponentAST::CanonicalLower
          lower = canonical.definition.as(ComponentAST::CanonicalLower)
          # Validate func_index is valid
          if lower.func_index >= @component.canonicals.size
            @errors << "Canonical #{index}: Invalid function index #{lower.func_index}"
          end
        when ComponentAST::CanonicalResourceNew, ComponentAST::CanonicalResourceDrop, ComponentAST::CanonicalResourceRep
          # Resource operations should reference valid resource types
          resource_index = case canonical.definition
                           when ComponentAST::CanonicalResourceNew
                             canonical.definition.as(ComponentAST::CanonicalResourceNew).resource_index
                           when ComponentAST::CanonicalResourceDrop
                             canonical.definition.as(ComponentAST::CanonicalResourceDrop).resource_index
                           when ComponentAST::CanonicalResourceRep
                             canonical.definition.as(ComponentAST::CanonicalResourceRep).resource_index
                           else
                             0_u32
                           end

          if resource_index >= @component.types.size
            @errors << "Canonical #{index}: Invalid resource type index #{resource_index}"
          else
            type_def = @component.types[resource_index].definition
            unless type_def.is_a?(ComponentAST::ResourceType)
              @errors << "Canonical #{index}: Type #{resource_index} is not a resource type"
            end
          end
        end
      end
    end

    # Validate start section
    private def validate_start
      if start = @component.start
        validate_canonical_index(start.func_index, "Start section")

        # Validate argument indices are valid value indices
        # (Note: Value section not yet implemented, so we can't fully validate this)
      end
    end

    # Validate type index
    private def validate_type_index(index : UInt32, context : String)
      if index >= @component.types.size
        @errors << "#{context}: Invalid type index #{index}"
      end
    end

    # Validate canonical index (function)
    private def validate_canonical_index(index : UInt32, context : String)
      if index >= @component.canonicals.size
        @errors << "#{context}: Invalid canonical function index #{index}"
      end
    end

    # Validate component index
    private def validate_component_index(index : UInt32, context : String)
      if index >= @component.components.size
        @errors << "#{context}: Invalid component index #{index}"
      end
    end

    # Validate instance index
    private def validate_instance_index(index : UInt32, context : String)
      if index >= @component.instances.size
        @errors << "#{context}: Invalid instance index #{index}"
      end
    end

    # Validate core module index
    private def validate_core_module_index(index : UInt32, context : String)
      if index >= @component.core_modules.size
        @errors << "#{context}: Invalid core module index #{index}"
      end
    end
  end
end
