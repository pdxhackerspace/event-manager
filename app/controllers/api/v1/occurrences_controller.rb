# Read-only "what is happening in this window" endpoint for a language model.
# Disabled (404) unless at least one of QUERY_API_TOKEN_PUBLIC and
# QUERY_API_TOKEN_MEMBERS is set. The token is accepted only as
# `Authorization: Bearer <token>`, same as MetricsController, so it never
# lands in access logs.
module Api
  module V1
    class OccurrencesController < ApplicationController
      skip_before_action :authenticate_user!, raise: false
      skip_before_action :load_site_config
      skip_forgery_protection

      before_action :require_token
      before_action :count_request

      # GET /api/v1/occurrences
      def index
        query = OccurrenceQuery.new(params, audience: @audience)
        if query.error
          render json: { error: query.error }, status: :bad_request
          return
        end

        render json: OccurrenceQuerySerializer.new(query, url_helpers: self).as_json
      end

      private

      def require_token
        public_token = ENV['QUERY_API_TOKEN_PUBLIC'].to_s
        members_token = ENV['QUERY_API_TOKEN_MEMBERS'].to_s
        return head :not_found if public_token.blank? && members_token.blank?

        provided = request.authorization.to_s[/\ABearer (.+)\z/, 1].to_s
        digest = Digest::SHA256.hexdigest(provided)
        # Always compare both so a missing token does not return faster than a wrong one.
        members_ok = token_match?(digest, members_token)
        public_ok = token_match?(digest, public_token)

        if members_ok
          @audience = :members
        elsif public_ok
          @audience = :public
        else
          response.headers['WWW-Authenticate'] = 'Bearer realm="occurrences"'
          head :unauthorized
        end
      end

      def token_match?(digest, expected)
        expected_digest = Digest::SHA256.hexdigest(expected.to_s)
        matched = ActiveSupport::SecurityUtils.secure_compare(digest, expected_digest)
        expected.present? && matched
      end

      def count_request
        QueryApiMetrics.record(@audience)
      end
    end
  end
end
