# frozen_string_literal: true

require 'spec_helper'
require 'rexml/document'
require 'app'

RSpec.describe 'topology API in XML' do
  include ApiHelper

  before do
    prepare_dirs
    register_topology('nw', 'ss', data)
  end

  let(:path) { '/topologies/nw/ss/topology' }
  let(:node) { { 'node-id' => 'R1', '_diff_state_' => { 'forward' => 'kept' } } }
  let(:data) do
    { 'ietf-network:networks' => { 'network' => [{ 'network-id' => 'layer3', 'node' => [node] }] } }
  end

  def get_with(accept, url = path)
    get url, {}, accept ? { 'HTTP_ACCEPT' => accept } : {}
  end

  [nil, '*/*', 'application/json', 'application/xml', 'text/html,application/xml;q=0.9,*/*;q=0.8',
   'application/yang-data+xml;q=0, application/json'].each do |accept|
    it "returns JSON with Accept: #{accept.inspect}" do
      get_with(accept)
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to include('application/json')
      expect(json_body).to eq(data)
    end
  end

  ['application/yang-data+xml', 'Application/YANG-Data+XML; charset=utf-8',
   'text/html, application/yang-data+xml;q=0.5'].each do |accept|
    it "returns XML with Accept: #{accept}" do
      get_with(accept)
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to start_with('application/yang-data+xml')
      expect(last_response.headers['Vary']).to eq('Accept')
      expect(last_response.body).not_to include('_diff_state_')
      root = REXML::Document.new(last_response.body).root
      expect([root.name, root.namespace]).to eq(['networks', 'urn:ietf:params:xml:ns:yang:ietf-network'])
      expect(REXML::XPath.match(root, '//node-id').map(&:text)).to eq(['R1'])
    end
  end

  it 'returns 404 for unknown snapshot' do
    get_with('application/yang-data+xml', '/topologies/nw/unknown/topology')
    expect(last_response.status).to eq(404)
    expect(json_body).to have_key('error')
  end

  context 'without any network' do
    let(:data) { { 'ietf-network:networks' => { 'network' => [] } } }

    it 'returns an XML document' do
      get_with('application/yang-data+xml')
      expect(last_response.status).to eq(200)
      expect(REXML::Document.new(last_response.body).root&.name).to eq('networks')
    end
  end

  context 'with invalid data' do
    let(:node) { { 'node-id' => 'R1', 'flag' => ['firewall'] } }

    it 'returns 422 with messages in JSON' do
      get_with('application/yang-data+xml')
      expect(last_response.status).to eq(422)
      expect(last_response.content_type).to include('application/json')
      expect(json_body['messages']).not_to be_empty
    end
  end

  it 'returns 503 if yanglint cannot be executed' do
    stub_const('ENV', ENV.to_h.merge('TOPOLINT_YANGLINT' => '/no/such/yanglint'))
    get_with('application/yang-data+xml')
    expect(last_response.status).to eq(503)
    expect(json_body['error']).to include('unavailable')
  end
end
