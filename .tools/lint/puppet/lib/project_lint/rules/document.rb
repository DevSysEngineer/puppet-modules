# frozen_string_literal: true

require 'yaml'

module ProjectLint
  class Rules
    # Inspect the YAML tree before conversion can silently discard duplicate keys.
    class Document
      def self.read(path, optional: false)
        raise Error, "#{File.basename(path)}: expected a regular file" unless File.lstat(path).file?

        File.read(path, encoding: 'UTF-8')
      rescue Errno::ENOENT
        raise Error, "#{File.basename(path)}: missing configuration" unless optional
      rescue SystemCallError
        raise Error, "#{File.basename(path)}: cannot read configuration"
      end

      def self.parse(text)
        stream = YAML.parse_stream(text)
        raise Error, 'expected one YAML document' unless stream.children.one?

        inspect_node(stream.children.first.root)
        YAML.safe_load(text, aliases: false, freeze: true)
      rescue Psych::Exception, ArgumentError, EncodingError
        raise Error, 'invalid YAML'
      end

      def self.inspect_node(node)
        raise Error, 'explicit YAML tags, anchors and aliases are forbidden' if node.tag || node.anchor

        check_keys(node.children) if node.mapping?
        node.children&.each { |child| inspect_node(child) }
      end

      def self.check_keys(children)
        keys = children.each_slice(2).map(&:first)
        raise Error, 'expected simple keys' unless keys.all?(&:scalar?)

        names = keys.map(&:value)
        raise Error, 'YAML merge keys are forbidden' if names.include?('<<')
        raise Error, 'duplicate YAML key' unless names.uniq.size == names.size
      end
    end
  end
end
