# frozen_string_literal: true

require 'tmpdir'
require 'topolint'
require 'lib/netomox_exp'
require 'lib/topology_builder/topology_builder'

# handling of the values in query results, which topology data does not allow as they are
RSpec.describe NetomoxExp::TopologyBuilder do
  describe 'bgp_proc layer' do
    let(:peer_header) do
      ',Node,VRF,Local_AS,Local_IP,Local_Interface,Confederation,Remote_AS,Remote_IP,Description,' \
        'Route_Reflector_Client,Cluster_ID,Peer_Group,Import_Policy,Export_Policy,Send_Community,Is_Passive'
    end
    let(:proc_header) do
      ',Node,VRF,Router_ID,Confederation_ID,Confederation_Members,Multipath_EBGP,Multipath_IBGP,' \
        'Multipath_Match_Mode,Neighbors,Route_Reflector,Tie_Breaker'
    end
    # eBGP peers (no Local_IP): the first one is in a connected segment, the other one is not
    let(:peer_rows) do
      ['0,site-a-br-1,default,65001,,,65100,65002,172.32.0.2,010,False,,20,[],[],False,False',
       '1,site-a-br-1,default,65001,,,,65003,203.0.113.9,,False,,,[],[],False,False']
    end
    let(:proc_row) { '0,site-a-br-1,default,172.16.0.1,,,False,False,EXACT_PATH,[],False,ARRIVAL_ORDER' }

    let(:data) do
      Dir.mktmpdir('bgp-spec') do |dir|
        FileUtils.cp_r("#{FixtureHelper.path('queries', 'mddo-fw', 'original_asis')}/.", dir)
        File.write(File.join(dir, 'bgp_peer_conf.csv'), "#{peer_header}\n#{peer_rows.join("\n")}\n")
        File.write(File.join(dir, 'bgp_proc_conf.csv'), "#{proc_header}\n#{proc_row}\n")
        described_class.generate_data(dir)
      end
    end
    let(:bgp_nw) { data['ietf-network:networks']['network'].find { |nw| nw['network-id'] == 'bgp_proc' } }
    let(:tp_attrs) do
      bgp_nw['node'].first['ietf-network-topology:termination-point'].to_h do |tp|
        [tp['tp-id'], tp['mddo-topology:bgp-proc-termination-point-attributes']]
      end
    end

    it 'keeps numeric-only description and peer-group as String' do
      expect(tp_attrs['peer_172.32.0.2']).to include('description' => '010', 'peer-group' => '20')
    end

    it 'complements local-ip of the eBGP peer from the supporting layer3 node' do
      expect(tp_attrs['peer_172.32.0.2']).to include('local-ip' => '172.32.0.1')
    end

    it 'complements confederation-id of the node from its peers' do
      expect(bgp_nw['node'].first['mddo-topology:bgp-proc-node-attributes']).to include('confederation-id' => 65_100)
    end

    it 'fills default values if the values are empty' do
      expect(tp_attrs['peer_203.0.113.9']).to include(
        'local-ip' => '', 'description' => '', 'peer-group' => '', 'cluster-id' => '',
        'confederation' => -1
      )
    end

    it 'generates valid data' do
      result = Topolint::Validator.new.validate(JSON.parse(JSON.generate(data)), networks: ['bgp_proc'])
      expect(result.messages.map { |m| "#{m.path} #{m.message}" }).to eq []
    end
  end

  describe 'numeric-only interface description' do
    let(:data) do
      Dir.mktmpdir('intf-spec') do |dir|
        FileUtils.cp_r("#{FixtureHelper.path('queries', 'mddo-fw', 'original_asis')}/.", dir)
        path = File.join(dir, 'interface_props.csv')
        table = CSV.read(path, headers: true)
        table.each { |row| row['Description'] = '0100' }
        File.write(path, table.to_csv)
        described_class.generate_data(dir)
      end
    end

    it 'is kept as String, and the data is valid' do
      layer3 = data['ietf-network:networks']['network'].find { |nw| nw['network-id'] == 'layer3' }
      tps = layer3['node'].flat_map { |n| n.fetch('ietf-network-topology:termination-point', []) }
      descriptions = tps.filter_map { |tp| tp.dig('mddo-topology:l3-termination-point-attributes', 'description') }
      expect(descriptions).to include('0100')
      expect(descriptions).to all(be_a(String))

      result = Topolint::Validator.new.validate(JSON.parse(JSON.generate(data)), networks: ['layer3'])
      expect(result.messages.map { |m| "#{m.path} #{m.message}" }).to eq []
    end
  end

  describe NetomoxExp::TopologyBuilder::CSVMapper::BgpPeerConfigurationTable do
    it 'reads numeric-only cluster-id as String' do
      Dir.mktmpdir('bgp-table-spec') do |dir|
        File.write(File.join(dir, 'bgp_peer_conf.csv'),
                   "Node,Cluster_ID,Import_Policy,Export_Policy,Route_Reflector_Client,Send_Community,Is_Passive\n" \
                   "r1,010,[],[],True,False,False\n")
        expect(described_class.new(dir).records.map(&:cluster_id)).to eq %w[010]
      end
    end
  end

  describe NetomoxExp::TopologyBuilder::OspfDataBuilder do
    it 'does not duplicate protocols redistributed by several export policies' do
      policies = { 'p1' => %w[static connected], 'p2' => %w[static bgp] }
      named_structures = instance_double(NetomoxExp::TopologyBuilder::CSVMapper::NamedStructuresTable)
      allow(named_structures).to receive(:find_record_by_node_structure_name) do |_node, name|
        instance_double(NetomoxExp::TopologyBuilder::CSVMapper::NamedStructuresTableRecord,
                        ospf_redistribute_protocols: policies[name])
      end
      builder = described_class.allocate
      builder.instance_variable_set(:@named_structures, named_structures)
      proc_rec = Struct.new(:node, :export_policy_sources).new('r1', policies.keys)

      attrs = builder.send(:ospf_node_redistribute_attrs, proc_rec)
      expect(attrs.map { |a| a[:protocol] }).to eq %w[static connected bgp]
    end
  end

  describe NetomoxExp::TopologyBuilder::L3DataBuilder do
    it 'does not duplicate prefixes of term-points in the same subnet' do
      tps = %w[192.168.0.1/24 192.168.0.2/24 192.168.1.1/24].map do |ip|
        Struct.new(:attribute).new({ ip_addrs: [ip] })
      end
      prefixes = described_class.allocate.send(:node_prefixes_at_l3_node, Struct.new(:tps).new(tps))
      expect(prefixes.map { |p| p[:prefix] }).to eq %w[192.168.0.0/24 192.168.1.0/24]
    end
  end

  describe NetomoxExp::TopologyBuilder::CSVMapper::NamedStructuresTableRecord do
    # structure definition (python-dict style string) of a policy that has the guards
    def record(*guards)
      statements = guards.map { |g| { class: 'org.batfish.datamodel.routing_policy.statement.If', guard: g } }
      definition = JSON.generate({ statements: }).tr('"', "'")
      described_class.new({ structure_definition: definition })
    end

    def match_protocol(protocols)
      { class: 'org.batfish.datamodel.routing_policy.expr.MatchProtocol', protocols: }.compact
    end

    it 'returns protocols without duplication and null' do
      disjunction = { class: 'org.batfish.datamodel.routing_policy.expr.Disjunction',
                      disjuncts: [match_protocol(%w[static]), {}] }
      rec = record(match_protocol(%w[static connected]), match_protocol(nil), disjunction)
      expect(rec.ospf_redistribute_protocols).to eq %w[static connected]
    end
  end
end
