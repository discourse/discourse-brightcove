# frozen_string_literal: true
module Brightcove
  class ApiError < StandardError
    attr_reader :status
    def initialize(message, status: nil)
      super(message)
      @status = status
    end
  end

  class API
    attr_accessor :id
    def initialize(id)
      @id = id
    end

    def delete
      self.class.cms_request(:delete, "videos/#{@id}")
    end

    def move_to_folder(folder_id)
      self.class.cms_request(:put, "folders/#{folder_id}/videos/#{@id}")
    end

    def get_ingest_url(filename)
      self.class.ingest_request(
        :get,
        "videos/#{@id}/upload-urls/discourse_#{@id}_#{CGI.escape(filename)}",
      )
    end

    def request_ingest(url, callback_url)
      self.class.ingest_request(
        :post,
        "videos/#{@id}/ingest-requests",
        master: {
          url: url,
        },
        callbacks: [callback_url],
      )
    end

    def self.create(name)
      response = cms_request(:post, "videos", name: name)
      self.new(response[:id])
    end

    REDIS_KEY = "brightcove_access_token"
    OAUTH_ENDPOINT = "https://oauth.brightcove.com/v4/access_token"
    TOKEN_TTL_MARGIN = 5

    CMS_BASE_URL = "https://cms.api.brightcove.com/v1/accounts/"
    INGEST_BASE_URL = "https://ingest.api.brightcove.com/v1/accounts/"

    def self.cms_request(method, path, body = {})
      request(method, "#{CMS_BASE_URL}#{SiteSetting.brightcove_account_id}/#{path}", body)
    end

    def self.ingest_request(method, path, body = {})
      request(method, "#{INGEST_BASE_URL}#{SiteSetting.brightcove_account_id}/#{path}", body)
    end

    def self.request(method, url, body = {})
      response =
        connection.run_request(
          method,
          url,
          body.to_json,
          { "Authorization" => "Bearer #{access_token}" },
        )

      return true if response.status == 204

      if [200, 201].include?(response.status)
        return JSON.parse(response.body, symbolize_names: true)
      end

      raise ApiError.new(
              "Brightcove Error #{response.status}: #{response.body}",
              status: response.status,
            )
    end

    def self.connection
      Faraday.new { |f| f.adapter FinalDestination::FaradayAdapter }
    end

    def self.access_token
      Discourse.redis.get(REDIS_KEY) || acquire_token
    end

    def self.acquire_token
      response =
        connection.post(
          OAUTH_ENDPOINT,
          URI.encode_www_form(grant_type: "client_credentials"),
          {
            "Authorization" =>
              "Basic #{Base64.strict_encode64("#{SiteSetting.brightcove_client_id}:#{SiteSetting.brightcove_client_secret}")}",
            "Content-Type" => "application/x-www-form-urlencoded",
          },
        )

      if response.status != 200
        raise ApiError.new(
                "Error acquiring access token: #{response.status}",
                status: response.status,
              )
      end
      data = JSON.parse(response.body, symbolize_names: true)

      access_token = data[:access_token]
      ttl = data[:expires_in] - TOKEN_TTL_MARGIN
      Discourse.redis.setex(REDIS_KEY, ttl, access_token)

      access_token
    end
  end
end
