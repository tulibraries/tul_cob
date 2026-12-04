# frozen_string_literal: true

class QuotedSearchFallbackService
  def initialize(search_service, blacklight_config)
    @search_service = search_service
    @blacklight_config = blacklight_config
  end

  def search_results(...)
    original_solr_path = @blacklight_config.solr_path
    @blacklight_config.solr_path = "single_quoted_search"
    exact_results = @search_service.search_results(...)
    return exact_results unless zero_results?(exact_results)

    @blacklight_config.solr_path = "search"
    @search_service.search_results(...)
  ensure
    if defined?(original_solr_path)
      @blacklight_config.solr_path = original_solr_path
    end
  end

  private

    def zero_results?(results)
      response = results.is_a?(Array) ? results.first : results
      response.respond_to?(:total) && response.total.to_i.zero?
    end
end
