require 'spec_helper'
require 'json'
require 'webmock/rspec'

describe 'RestApi endpoints' do
  let(:host) { 'rest.fra-01.braze.eu' }
  let(:api) { BrazeClient::RestApi.new(BrazeClient::ApiClient.new(config)) }
  let(:config) do
    BrazeClient::Configuration.new.tap do |c|
      c.access_token = 'test-token'
      c.server_variables[:host] = host
    end
  end

  def stub_braze(path, status: 200, body: { message: 'success' }, headers: {})
    stub_request(:post, "https://#{host}#{path}")
      .to_return(status: status, body: body.to_json,
                 headers: { 'Content-Type' => 'application/json' }.merge(headers))
  end

  describe 'merge_users' do
    let(:merge_updates) do
      [{ identifier_to_merge: { external_id: 'old' }, identifier_to_keep: { external_id: 'new' } }]
    end

    it 'posts merge_updates and returns the parsed body' do
      stub_braze('/users/merge', status: 202)

      expect(api.merge_users(merge_updates: merge_updates)).to eq(message: 'success')
      expect(WebMock).to have_requested(:post, "https://#{host}/users/merge")
        .with(body: { merge_updates: merge_updates }.to_json,
              headers: { 'Authorization' => 'Bearer test-token', 'Content-Type' => 'application/json' })
    end

    it 'rejects more than 50 merge_updates before making a request' do
      expect { api.merge_users(merge_updates: merge_updates * 51) }
        .to raise_error(ArgumentError, /at most 50 'merge_updates'/)
      expect(WebMock).not_to have_requested(:post, "https://#{host}/users/merge")
    end

    it 'raises ApiError carrying the HTTP status on a fatal error' do
      stub_braze('/users/merge', status: 400, body: { message: "'merge_updates' must be an array of objects" })

      expect { api.merge_users(merge_updates: merge_updates) }
        .to raise_error(BrazeClient::ApiError) { |error| expect(error.code).to eq(400) }
    end

    it 'raises RateLimitError on 429' do
      stub_braze('/users/merge', status: 429, body: { message: 'Over rate limit' })

      expect { api.merge_users(merge_updates: merge_updates) }
        .to raise_error(BrazeClient::RateLimitError) { |error| expect(error.code).to eq(429) }
    end

    it 'reads Retry-After when Braze sends one' do
      stub_braze('/users/merge', status: 429, body: { message: 'Over rate limit' },
                                 headers: { 'Retry-After' => '30' })

      expect { api.merge_users(merge_updates: merge_updates) }
        .to raise_error(BrazeClient::RateLimitError) { |error| expect(error.retry_after).to eq(30) }
    end

    it 'returns no retry_after rather than zero when the header is unusable' do
      stub_braze('/users/merge', status: 429, body: { message: 'Over rate limit' },
                                 headers: { 'Retry-After' => 'later' })

      expect { api.merge_users(merge_updates: merge_updates) }
        .to raise_error(BrazeClient::RateLimitError) { |error| expect(error.retry_after).to be_nil }
    end

    it 'accepts exactly the documented maximum' do
      stub_braze('/users/merge')

      at_limit = Array.new(50) do |i|
        { identifier_to_merge: { external_id: "old#{i}" }, identifier_to_keep: { external_id: "new#{i}" } }
      end

      expect { api.merge_users(merge_updates: at_limit) }.not_to raise_error
    end

    it 'counts string keys as well as symbol keys' do
      over_limit = Array.new(51) { { identifier_to_merge: {}, identifier_to_keep: {} } }

      expect { api.merge_users('merge_updates' => over_limit) }.to raise_error(ArgumentError, /at most 50/)
      expect(WebMock).not_to have_requested(:post, "https://#{host}/users/merge")
    end

    it 'skips the guard when client-side validation is off' do
      config.client_side_validation = false
      stub_braze('/users/merge')

      expect { api.merge_users(merge_updates: Array.new(51) { {} }) }.not_to raise_error
    end
  end

  describe 'export_user_ids' do
    it 'posts identifiers and returns the exported users' do
      stub_braze('/users/export/ids', body: { message: 'success', users: [{ external_id: 'a' }], invalid_user_ids: [] })

      response = api.export_user_ids(external_ids: %w[a], fields_to_export: %w[external_id email])

      expect(response[:users]).to eq([{ external_id: 'a' }])
      expect(WebMock).to have_requested(:post, "https://#{host}/users/export/ids")
        .with(body: { external_ids: ['a'], fields_to_export: %w[external_id email] }.to_json)
    end

    it 'rejects more than 50 of one identifier type before making a request' do
      expect { api.export_user_ids(external_ids: Array.new(51, 'a')) }
        .to raise_error(ArgumentError, /at most 50 'external_ids'/)
      expect { api.export_user_ids(user_aliases: Array.new(51, {})) }
        .to raise_error(ArgumentError, /at most 50 'user_aliases'/)
      expect(WebMock).not_to have_requested(:post, "https://#{host}/users/export/ids")
    end

    it 'allows both identifier types up to the cap each, since Braze counts them separately' do
      stub_braze('/users/export/ids')

      expect { api.export_user_ids(external_ids: Array.new(50, 'a'), user_aliases: Array.new(50, {})) }
        .not_to raise_error
    end
  end

  describe 'track_users' do
    it 'posts attributes and events' do
      stub_braze('/users/track', body: { message: 'success', attributes_processed: 1, events_processed: 1 })

      response = api.track_users(attributes: [{ external_id: 'a', foo: 'bar' }],
                                 events: [{ external_id: 'a', name: 'e', time: '2026-08-19T00:00:00Z' }])

      expect(response.message).to eq('success')
      expect(WebMock).to have_requested(:post, "https://#{host}/users/track")
    end

    it 'rejects more than 75 objects across attributes, events and purchases' do
      expect do
        api.track_users(attributes: Array.new(40, { external_id: 'a' }),
                        events: Array.new(30, { external_id: 'a' }),
                        purchases: Array.new(6, { external_id: 'a' }))
      end.to raise_error(ArgumentError, /at most 75 objects/)
      expect(WebMock).not_to have_requested(:post, "https://#{host}/users/track")
    end
  end
end
