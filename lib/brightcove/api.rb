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
      uri = URI(url)
      response =
        FinalDestination::HTTP.start(
          uri.hostname,
          uri.port,
          use_ssl: uri.is_a?(URI::HTTPS),
        ) do |http|
          http.send_request(
            method.to_s.upcase,
            uri.request_uri,
            body.to_json,
            { "Authorization" => "Bearer #{access_token}" },
          )
        end

      return true if response.code.to_i == 204

      if [200, 201].include?(response.code.to_i)
        return JSON.parse(response.body, symbolize_names: true)
      end

      raise ApiError.new("Brightcove Error #{response.code.to_i}", status: response.code.to_i)
    end

    def self.access_token
      Discourse.redis.get(REDIS_KEY) || acquire_token
    end

    def self.acquire_token
      response =
        FinalDestination::HTTP.post(
          URI(OAUTH_ENDPOINT),
          URI.encode_www_form({ grant_type: "client_credentials" }),
          {
            "Authorization" =>
              "Basic #{Base64.strict_encode64("#{SiteSetting.brightcove_client_id}:#{SiteSetting.brightcove_client_secret}")}",
          }.merge({ "Content-Type" => "application/x-www-form-urlencoded" }),
        )

      if response.code.to_i != 200
        raise ApiError.new(
                "Error acquiring access token: #{response.code.to_i}",
                status: response.code.to_i,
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
