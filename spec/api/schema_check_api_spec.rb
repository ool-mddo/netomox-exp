# frozen_string_literal: true

require 'spec_helper'
require 'app'

RSpec.describe 'YANG schema check API' do
  include ApiHelper

  before { prepare_dirs }

  around do |example|
    saved = ENV.fetch('NETOMOX_EXP_SCHEMA_CHECK', nil)
    example.run
    ENV['NETOMOX_EXP_SCHEMA_CHECK'] = saved
  end

  let(:path) { '/topologies/nw/ss/topology' }
  let(:valid_data) do
    node = { 'node-id' => 'R1' }
    { 'ietf-network:networks' => { 'network' => [{ 'network-id' => 'layer3', 'node' => [node] }] } }
  end
  let(:invalid_data) do
    node = { 'node-id' => 'R1', 'flag' => ['firewall'] }
    { 'ietf-network:networks' => { 'network' => [{ 'network-id' => 'layer3', 'node' => [node] }] } }
  end

  def register(data, mode)
    ENV['NETOMOX_EXP_SCHEMA_CHECK'] = mode
    register_topology('nw', 'ss', data)
  end

  def saved_data
    file = File.join(ApiHelper::TOPOLOGIES_DIR, 'nw', 'ss', 'topology.json')
    File.exist?(file) ? JSON.parse(File.read(file)) : nil
  end

  describe 'GET verify_schema' do
    it 'returns no messages for valid data' do
      register(valid_data, 'off')
      get "#{path}/verify_schema"
      expect(last_response.status).to eq(200)
      expect(json_body).to eq('checkup' => 'yang schema check', 'messages' => [])
    end

    it 'returns messages with status 200 for invalid data' do
      register(invalid_data, 'off')
      get "#{path}/verify_schema", layer: 'layer3'
      expect(last_response.status).to eq(200)
      expect(json_body['messages'].map { |m| m['severity'] }).to include('error')
    end

    it 'returns 404 for unknown snapshot or layer' do
      get '/topologies/nw/unknown/topology/verify_schema'
      expect(last_response.status).to eq(404)
      register(valid_data, 'off')
      get "#{path}/verify_schema", layer: 'layer9'
      expect(last_response.status).to eq(404)
    end

    it 'returns 503 if yanglint cannot be executed' do
      register(valid_data, 'off')
      stub_const('ENV', ENV.to_h.merge('TOPOLINT_YANGLINT' => '/no/such/yanglint'))
      get "#{path}/verify_schema"
      expect(last_response.status).to eq(503)
    end
  end

  describe 'check at saving topology data' do
    let(:log) { StringIO.new }

    before { allow(NetomoxExp::RestApiBase).to receive(:logger).and_return(Logger.new(log)) }

    ['warn', '', 'unknown'].each do |mode|
      it "saves invalid data and logs violations in mode `#{mode}`" do
        register(invalid_data, mode)
        expect(last_response.status).to eq(201)
        expect(json_body).to eq(invalid_data)
        expect(saved_data).to eq(invalid_data)
        expect(log.string).to match(%r{\[schema-check\] nw/ss: \d+ violations})
      end
    end

    it 'does not check in off mode' do
      register(invalid_data, 'off')
      expect(saved_data).to eq(invalid_data)
      expect(log.string).not_to include('[schema-check]')
    end

    it 'saves valid data in strict mode' do
      register(valid_data, 'strict')
      expect(last_response.status).to eq(201)
      expect(saved_data).to eq(valid_data)
    end

    it 'refuses invalid data in strict mode, and keeps the existing data' do
      register(valid_data, 'off')
      register(invalid_data, 'strict')
      expect(last_response.status).to eq(422)
      expect(json_body['messages']).not_to be_empty
      expect(saved_data).to eq(valid_data)
    end

    it 'logs an unknown mode' do
      register(valid_data, 'unknown')
      expect(log.string).to include('unknown NETOMOX_EXP_SCHEMA_CHECK=unknown')
    end

    it 'logs only the first 10 violations' do
      nodes = (1..12).map { |i| { 'node-id' => "R#{i}", 'flag' => ['firewall'] } }
      data = { 'ietf-network:networks' => { 'network' => [{ 'network-id' => 'layer3', 'node' => nodes }] } }
      register(data, 'warn')
      expect(log.string).to include('nw/ss: 12 violations')
      expect(log.string.scan('[schema-check] nw/ss: error').length).to eq(10)
    end

    it 'finds a number written as a string (as in data of bgp-policy-parser)' do
      attr = { 'policy' => [{ 'name' => 'p', 'default' => { 'actions' => [{ 'metric' => '10' }] } }] }
      node = { 'node-id' => 'R1', 'mddo-topology:bgp-proc-node-attributes' => attr }
      network = { 'network-id' => 'bgp_proc', 'network-types' => { 'mddo-topology:bgp-proc-network' => {} },
                  'node' => [node] }
      register({ 'ietf-network:networks' => { 'network' => [network] } }, 'strict')
      expect(last_response.status).to eq(422)
      expect(json_body['messages'].map { |m| m['path'] }.join).to include('metric')
    end

    # the gem is missing, or yanglint cannot be executed
    {
      'the gem cannot be loaded' => lambda {
        allow_any_instance_of(NetomoxExp::SchemaChecker).to receive(:require).and_raise(LoadError, 'no topolint')
      },
      'yanglint cannot be executed' => lambda {
        stub_const('ENV', ENV.to_h.merge('TOPOLINT_YANGLINT' => '/no/such/yanglint'))
      }
    }.each do |reason, break_check|
      context "when #{reason}" do
        # NOTE: `register` changes ENV, which must be done before ENV is replaced
        def register_broken(mode, break_check)
          ENV['NETOMOX_EXP_SCHEMA_CHECK'] = mode
          instance_exec(&break_check)
          register_topology('nw', 'ss', valid_data)
        end

        it 'saves the data in warn mode' do
          register_broken('warn', break_check)
          expect(last_response.status).to eq(201)
          expect(saved_data).to eq(valid_data)
          expect(log.string).to include('could not check')
        end

        it 'refuses the data with 503 in strict mode' do
          register_broken('strict', break_check)
          expect(last_response.status).to eq(503)
          expect(saved_data).to be_nil
        end
      end
    end
  end
end
