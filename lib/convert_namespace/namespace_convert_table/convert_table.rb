# frozen_string_literal: true

require_relative 'node_name_table'
require_relative 'term_point_name_table'
require_relative 'ospf_proc_id_table'
require_relative 'static_route_tp_table'

module NetomoxExp
  module ConvertNamespace
    # convert table
    class ConvertTable
      # @!attribute [r] node_name_table
      #   @return [NodeNameTable]
      # @!attribute [r] tp_name_table
      #   @return [TermPointNameTable]
      # @!attribute [r] ospf_proc_id_table
      #   @return [OspfProcIdTable]
      # @!attribute [r] static_route_tp_table
      #   @return [StaticRouteTpTable]
      attr_reader :node_name_table, :tp_name_table, :ospf_proc_id_table, :static_route_tp_table
      alias node_name node_name_table
      alias tp_name tp_name_table
      alias ospf_proc_id ospf_proc_id_table
      alias static_route_tp static_route_tp_table

      def initialize
        # convert tables
        @node_name_table = NodeNameTable.new
        @tp_name_table = TermPointNameTable.new(@node_name_table)
        @ospf_proc_id_table = OspfProcIdTable.new(@node_name_table)
        @static_route_tp_table = StaticRouteTpTable.new(@node_name_table)
      end

      # @return [Hash]
      def to_hash
        {
          'node_name_table' => @node_name_table.to_data,
          'tp_name_table' => @tp_name_table.to_data,
          'ospf_proc_id_table' => @ospf_proc_id_table.to_data,
          'static_route_tp_table' => @static_route_tp_table.to_data
        }
      end

      # @param [Hash] topology_data Topology data (RFC8345 Hash)
      # @param [Hash] usecase_params Usecase parameters (optional)
      # @return [void]
      def load_from_topology(topology_data, usecase_params = {})
        src_nws = Netomox::Topology::Networks.new(topology_data)
        fw_names = extract_l3_firewall_node_names(topology_data)
        all_tables.each { |t| t.firewall_node_names = fw_names }

        @node_name_table.make_table(src_nws) # MUST at first (in use making other tables)
        @tp_name_table.make_table(src_nws, usecase_params)
        @ospf_proc_id_table.make_table(src_nws)
        @static_route_tp_table.make_table(src_nws)
      end

      private

      # @return [Array<ConvertTableBase>] All sub-tables
      def all_tables
        [@node_name_table, @tp_name_table, @ospf_proc_id_table, @static_route_tp_table]
      end

      # @param [Hash] topology_data Topology data (RFC8345 Hash)
      # @return [Set<String>] Set of firewall node names
      #   (from `flag` of l3 node attribute, or from top-level "flag" of the node (old form))
      def extract_l3_firewall_node_names(topology_data)
        networks = topology_data.dig('ietf-network:networks', 'network') || []
        l3_nw = networks.find { |nw| nw['network-id'] == 'layer3' }
        return Set.new unless l3_nw

        (l3_nw['node'] || [])
          .select { |n| firewall_flag?(n) }
          .to_set { |n| n['node-id'] }
      end

      # @param [Hash] node Node data (RFC8345 Hash)
      # @return [Boolean] True if the node has "firewall" flag
      def firewall_flag?(node)
        flags = [node.dig('mddo-topology:l3-node-attributes', 'flag'), node['flag']]
        flags.any? { |f| f&.include?('firewall') }
      end

      public

      # @param [Hash] given_table_data Convert table data
      # @return [void]
      def reload(given_table_data)
        @node_name_table.load_table(given_table_data['node_name_table'])
        @tp_name_table.load_table(given_table_data['tp_name_table'])
        @ospf_proc_id_table.load_table(given_table_data['ospf_proc_id_table'])
        @static_route_tp_table.load_table(given_table_data['static_route_tp_table'])
      end
    end
  end
end
