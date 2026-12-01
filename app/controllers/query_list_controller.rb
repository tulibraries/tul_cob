# frozen_string_literal: true

class QueryListController < ApplicationController
  include Blacklight::Searchable
  include PermittedSearchParams

  bot_challenge only: :show, if: -> { query_list_challenge? }

  caches_action :show, expires_in: 1.hours, cache_path: Proc.new { |c| c.request.url }
  prepend_before_action :permit_query_list_search_parameters, only: :show

  def show
    resp = search_service.search_results

    @docs = resp.docs
    @footer_field = params["footer_field"]
    render layout: false
  end

  private

    def query_list_challenge?
      Flipflop.bot_challenge? &&
        request.headers["X-Query-List-Fetch"] != "true" &&
        (current_user.nil? || current_user.guest?)
    end

    def permit_query_list_search_parameters
      fields = [ :footer_field, :filter_id ]
      missing_fields = fields.reject { |field| blacklight_config.search_state_fields.include?(field) }
      blacklight_config.search_state_fields += missing_fields if missing_fields.any?
      permit_search_parameters
    end
end
