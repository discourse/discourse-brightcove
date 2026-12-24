# frozen_string_literal: true

RSpec.describe "Brightcove video ownership" do
  let!(:ingest_request_stub) do
    stub_request(
      :post,
      "https://ingest.api.brightcove.com/v1/accounts/987654321/videos/12/ingest-requests",
    ).to_return(status: 204)
  end

  before do
    SiteSetting.brightcove_enabled = true
    SiteSetting.brightcove_account_id = "987654321"
    SiteSetting.brightcove_client_id = 123
    SiteSetting.brightcove_client_secret = "abc"
  end

  fab!(:user)
  fab!(:other_user, :user)

  before { sign_in(user) }

  it "prevents uploaders from using videos they do not own or ingesting completed videos" do
    Brightcove::Video.create!(
      video_id: "12",
      secret_access_key: "other-secret",
      state: "pending",
      api_request_url: "https://hello.world/other.mp4",
      user: other_user,
    )
    Brightcove::Video.create!(
      video_id: "13",
      secret_access_key: "own-secret",
      state: "ready",
      api_request_url: "https://hello.world/ready.mp4",
      user: user,
    )
    ready_ingest_request_stub =
      stub_request(
        :post,
        "https://ingest.api.brightcove.com/v1/accounts/987654321/videos/13/ingest-requests",
      ).to_return(status: 204)

    get "/brightcove/sign/12.json", params: { to_sign: "some string", datetime: "20180512T12:00Z" }
    sign_response = { status: response.status, body: response.body }

    post "/brightcove/ingest/12.json"
    other_ingest_response = { status: response.status, body: response.body }

    post "/brightcove/ingest/13.json"
    ready_ingest_response = { status: response.status, body: response.body }

    aggregate_failures do
      expect(sign_response[:status]).to eq(404)
      expect(sign_response[:body]).to include("errors")
      expect(other_ingest_response[:status]).to eq(404)
      expect(other_ingest_response[:body]).to include("errors")
      expect(ready_ingest_response[:status]).to eq(404)
      expect(ready_ingest_response[:body]).to include("errors")
      expect(ingest_request_stub).not_to have_been_requested
      expect(ready_ingest_request_stub).not_to have_been_requested
    end
  end
end
