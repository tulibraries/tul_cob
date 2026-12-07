# frozen_string_literal: true

module BentoSearch
  class BlacklightEngine
    include BentoSearch::SearchEngine

    delegate :blacklight_config, :search_service_class, to: ::SearchController

    def search_implementation(args)
      query = args.fetch(:query, "")
      per_page = args.fetch(:per_page)

      user_params = { q: query, per_page: }
      search_service = build_search_service(user_params)

      response = search_service.search_results(&proc_availability_facet_only)
      results(response)
    end

    def build_search_service(user_params)
      config = blacklight_config
      search_state = Blacklight::SearchState.new(user_params, config)
      search_service = search_service_class.new(config:, search_state:)

      return search_service unless quoted_query?(user_params[:q]) && quoted_search_fallback?

      ::QuotedSearchFallbackService.new(search_service, config)
    end

    def proc_availability_facet_only
      Proc.new { |builder|
        builder.append(:availability_facet_only)
      }
    end

    def results(response)
      results = BentoSearch::Results.new
      availability_facet =
        response.facet_counts&.dig("facet_fields", "availability_facet")
        .to_a.each_slice(2).to_h

      response = response["response"]

      results.total_items = {
        query_total: response["numFound"],
        online_total: availability_facet["Online"]
      }

      response["docs"].each do |doc|
        results << conform_to_bento_result(doc)
      end

      results
    end

    def conform_to_bento_result(item)
      BentoSearch::ResultItem.new(title: item.fetch("title_truncated_display", []).first,
        authors: item.fetch("creator_display", []).map { |author| BentoSearch::Author.new(display: author.tr("|", " ")) },
        publisher: item.fetch("imprint_display", []).join(" "),
        link: doc_link(item["id"]),
        custom_data: SolrDocument.new(item))
    end

    def doc_link(id)
      Rails.application.routes.url_helpers.solr_document_path(id)
    end

    def url(helper)
      params = helper.params.slice(:q)
      helper.search_catalog_path(params)
    end

    def view_link(total = nil, helper)
      url = url(helper)
      link_text = "See all catalog results"
      helper.link_to link_text, url, class: "bento-full-results"
    end

    private

      def quoted_search_fallback?
        true
      end

      def quoted_query?(query)
        query = query.to_s.strip
        return false if query.length < 2

        quote = query[0]
        %w[" '].include?(quote) && query[-1] == quote
      end
  end
end
