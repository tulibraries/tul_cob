# frozen_string_literal: true

require "rails_helper"

RSpec.describe CatalogController, type: :controller do

  let(:doc_id) { "991012041239703811" }
  let(:mock_response) { instance_double(Blacklight::Solr::Response) }
  let(:mock_document) { instance_double(SolrDocument) }
  let(:search_service) { instance_double(Blacklight::SearchService) }
  let(:doc) { Hash.new }
  let(:options) { { blacklight_config: controller.blacklight_config } }
  let(:document) { SolrDocument.new(doc, options) }

  describe "bot challenge behavior" do
    around do |example|
      config =
        BotChallengePage::BotChallengePageController.bot_challenge_config
      original_enabled = config.enabled

      config.enabled = true
      example.run
    ensure
      config.enabled = original_enabled
    end

    before do
      allow(controller).to receive(:bot_challenge?).and_return(true)
    end

    it "returns the bot challenge before search session tracking" do
      expect(controller).not_to receive(:set_current_search_session)

      get :index, params: { q: "bot challenge characterization" }

      expect(response).to have_http_status(:forbidden)
    end

    it "returns the bot challenge for staff views" do
      get :librarian_view, params: { id: doc_id }

      expect(response).to have_http_status(:forbidden)
    end

    it "returns the bot challenge for record pages" do
      get :show, params: { id: doc_id }

      expect(response).to have_http_status(:forbidden)
    end

    context "with a valid bot challenge pass" do
      before do
        challenge_controller =
          BotChallengePage::BotChallengePageController
        config = challenge_controller.bot_challenge_config

        session[config.session_passed_key] = {
          challenge_controller::SESSION_DATETIME_KEY =>
            Time.now.utc.iso8601,
          challenge_controller::SESSION_FINGERPRINT_KEY =>
            config.session_valid_fingerprint.call(request)
        }
      end

      it "preserves normal catalog access without another challenge" do
        get :index, params: { q: "passed challenge characterization" }

        expect(response).to have_http_status(:ok)
      end
    end

    context "with a matching CookieChimp signature" do
      let(:cookiechimp_signature) { "cookiechimp-signature" }

      before do
        request.headers["x-cookiechimp-signature"] = cookiechimp_signature
        Rails.configuration.apis["turnstile"]["cookiechimp_signature"] = cookiechimp_signature
      end

      it "preserves normal catalog access without a bot challenge" do
        get :index, params: { q: "cookiechimp crawler characterization" }

        expect(response).to have_http_status(:ok)
      end
    end

    context "with a non-matching CookieChimp signature" do
      before do
        Rails.configuration.apis["turnstile"]["cookiechimp_signature"] = "cookiechimp_signature"
        request.headers["x-cookiechimp-signature"] = "invalid-signature"
      end

      it "requires the bot challenge" do
        get :index, params: { q: "invalid cookiechimp characterization" }

        expect(response).to have_http_status(:forbidden)
      end
    end

    context "with a stale login marker" do
      before do
        cookies[LoginCookie::LOGIN_COOKIE_NAME] = LoginCookie::LOGIN_COOKIE_VALUE
      end

      it "clears the marker and requires the bot challenge" do
        get :index, params: { q: "stale login marker characterization" }

        expect(response).to have_http_status(:forbidden)
        expect(response.headers["Set-Cookie"]).to match(
          /#{LoginCookie::LOGIN_COOKIE_NAME}=;/
        )
      end
    end

    context "with an invalid unsigned login marker" do
      before do
        cookies[LoginCookie::LOGIN_COOKIE_NAME] = "forged"
      end

      it "clears the marker and requires the bot challenge" do
        get :index, params: { q: "invalid login marker characterization" }

        expect(response).to have_http_status(:forbidden)
        expect(cookies.signed[LoginCookie::LOGIN_COOKIE_NAME]).to be_nil
        expect(response.headers["Set-Cookie"]).to match(
          /#{LoginCookie::LOGIN_COOKIE_NAME}=;/
        )
      end
    end

    context "when the global bot challenge configuration is disabled" do
      before do
        BotChallengePage::BotChallengePageController
          .bot_challenge_config
          .enabled = false
      end

      it "preserves normal catalog access" do
        get :index, params: { q: "globally disabled challenge characterization" }

        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "blacklight configuration" do
    it "uses checkbox bookmark controls in catalog results" do
      expect(controller.blacklight_config.bookmark_icon_component).to be_nil
    end

    it "uses application-owned component classes for customized Blacklight components" do
      index_config = controller.blacklight_config.index

      expect(index_config.constraints_component).to eq(LibrarySearch::ConstraintsComponent)
      expect(index_config.facet_group_component).to eq(LibrarySearch::FacetGroupComponent)
      expect(index_config.search_bar_component).to eq(LibrarySearch::SearchBarComponent)
      expect(controller.blacklight_config.facet_fields["pub_date_sort"].component).to eq(LibrarySearch::RangeFacetComponent)
    end
  end

  describe "show action" do
    it "gets the staff_view_path" do
      get :show, params: { id: doc_id }
      expect(staff_view_path).to eq("/catalog/#{doc_id}/staff_view")
    end

    it "is properly routed for staff_view" do
      expect(get: "/catalog/:id/staff_view").to route_to(controller: "catalog", action: "librarian_view", id: ":id")
    end

    context "when the record is suppressed" do
      it "raises a record not found error if the record is suppressed", with_rescue: true do
        allow(search_service).to receive(:fetch).with(doc_id).and_raise(Blacklight::Exceptions::RecordNotFound)
        allow(controller).to receive(:search_service).and_return(search_service)

        get :show, params: { id: doc_id }
        expect(response).to render_template("errors/not_found")
      end
    end
  end


  describe "GET index as json" do
    render_views
    before do
      get(:index, params: { q: "education" }, format: :json)
    end
    let(:docs) { JSON.parse(response.body)["data"] }
    # Collect the keys from the document hashes into a single array
    let(:docs_keys) { docs.collect { |doc| doc["attributes"].keys }.flatten.uniq }
    let(:expected_keys) {
      %w[ creator_display imprint_display ]
    }

    context "an individual index result" do
      it "has an the expected fields" do
        expected_keys.each do |key|
          expect(docs_keys).to include key
        end
      end
    end
  end

  describe "using lower case boolean operators in normal search" do
    render_views
    it "does not error on lowercase boolean operators" do
      config = controller.blacklight_config
      lower_state = Blacklight::SearchState.new({ q: "home or work" }, config)
      upper_state = Blacklight::SearchState.new({ q: "home OR work" }, config)
      response_lower = Blacklight::SearchService.new(config:, search_state: lower_state).search_results
      response_upper = Blacklight::SearchService.new(config:, search_state: upper_state).search_results

      expect(response_lower.total).to be_a(Integer)
      expect(response_upper.total).to be_a(Integer)
    end
  end

  describe "using & or and produce the same results" do
    render_views
    let(:letters_and) { JSON.parse(get(:index, params: { q: "pride and prejudice" }, format: :json).body)["meta"]["pages"]["total_count"] }
    let(:ampers_and) { JSON.parse(get(:index, params: { q: "pride & prejudice" }, format: :json).body)["meta"]["pages"]["total_count"] }

    it "returns the same number of results" do
      expect(letters_and).to eql ampers_and
    end
  end

  describe "single_quoted_search vs non_single_quoted_search" do
    render_views
    let(:single_quoted_search_count) { JSON.parse(get(:index, params: { q: "'readers'" }, format: :json).body)["meta"]["pages"]["total_count"] }
    let(:non_single_quoted_search_count) { JSON.parse(get(:index, params: { q: "readers" }, format: :json).body)["meta"]["pages"]["total_count"] }

    it "returns a response for quoted and non-quoted search" do
      expect(single_quoted_search_count).to be_a(Integer)
      expect(non_single_quoted_search_count).to be_a(Integer)
    end
  end

  # TODO: I noticed this durig bl-9 upgrade. This test passes because 22293201420003811 have been removed from fixtures.
  # Should we just remove this test or should we add a new fixture that tests what it's trying to check.
  # Note that 22293201420003811 is still present in production, but now total_count == 1.
  describe "Boundwith Host records should not have been indexed" do
    render_views
    let(:bwh) { JSON.parse(get(:index, params: { q: "22293201420003811" }, format: :json).body)["meta"]["pages"]["total_count"] }

    it "returns no results" do
      expect(bwh).to eql 0
    end
  end

  describe "#purchase_order/#purchase_order_action" do
    before do
      allow(controller).to receive(:purchase_order_action) {}
    end

    context "user is not logged in" do
      it "does not allow access to purchase order action" do
        get :purchase_order, params: { id: doc_id }
        expect(response).not_to be_successful

        post :purchase_order_action, params: { id: doc_id }
        expect(response).not_to be_successful
      end
    end

    context "user is logged in" do
      let(:user) { FactoryBot.create(:user) }
      let(:allow_purchase) { true }

      before do
        sign_in user
        allow(controller).to receive(:current_user) { user }
        allow(user).to receive(:can_purchase_order?) { allow_purchase }
      end

      context "user group is allowed to purchase order" do
        it "allows access to purchase order action" do
          get :purchase_order, params: { id: doc_id }
          expect(response).to be_successful

          post :purchase_order_action, params: { id: doc_id }
          expect(response).to be_successful
        end
      end

      context "user group is not allowed to purchase order" do
        let(:allow_purchase) { false }

        it "does not allow access to purchase order action" do
          get :purchase_order, params: { id: doc_id }
          expect(response).not_to be_successful

          post :purchase_order_action, params: { id: doc_id }
          expect(response).not_to be_successful
        end
      end
    end
  end

  describe "GET email" do
    context "when the user is not logged in" do
      it "redirects to the login page" do
        get :email, params: { id: doc_id }

        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end

  describe "#do_with_json_logger" do
    before do
      allow(controller).to receive(:json_request_logger) {}
      allow(Time).to receive(:now) { "boo" }
    end

    it "yields the passed in block" do
      expect(controller.do_with_json_logger({}) { "foo" }).to eq("foo")
    end

    it "logs the passed in param with start time" do
      controller.do_with_json_logger(foo: "bar")
      expect(controller).to have_received(:json_request_logger).with(foo: "bar", start: "boo")
    end

    context "passed in block throws an error" do
      it "logs the passed in param plus the error" do
        controller.do_with_json_logger(foo: "bar") { raise StandardError } rescue nil
        expect(controller).to have_received(:json_request_logger).with(foo: "bar", error: "StandardError", start: "boo")
      end
    end

    context "passed in block return response to loggable" do
      it "merges loggable with log" do
        controller.do_with_json_logger(foo: "bar") { OpenStruct.new(loggable: { bizz: "buzz" }) }
        expect(controller).to have_received(:json_request_logger).with(foo: "bar", bizz: "buzz", start: "boo")
      end

      it "does not raise when loggable is a string" do
        expect {
          controller.do_with_json_logger(foo: "bar") { OpenStruct.new(loggable: "bad payload") }
        }.not_to raise_error
        expect(controller).to have_received(:json_request_logger).with(foo: "bar", start: "boo")
      end

      it "does not raise when loggable is an array" do
        expect {
          controller.do_with_json_logger(foo: "bar") { OpenStruct.new(loggable: [1, 2, 3]) }
        }.not_to raise_error
        expect(controller).to have_received(:json_request_logger).with(foo: "bar", start: "boo")
      end
    end

    context "raised error message if JSON parsable" do
      it "parses the error message as json and merges to log" do
        message = { error: "foo", bizz: "buzz" }.to_json
        controller.do_with_json_logger(foo: "bar") { raise StandardError.new(message) } rescue nil
        expect(controller).to have_received(:json_request_logger).with(foo: "bar", "error" => "foo", "bizz" => "buzz", start: "boo")
      end
    end
  end

  describe "general param handling" do
    it "should remove duplicate facet param values" do
      expect(controller).to be_a_kind_of(ApplicationController)
      get :index, params: { f: { format: [:Book, :Book] } }
      expect(controller.params["f"]["format"].size).to eq(1)
    end

    it "returns bad request for invalid facet param shape" do
      get :index, params: { f: "not_a_hash" }
      expect(response).to have_http_status(:bad_request)
    end

    it "keeps valid nested search parameters and drops unrelated values" do
      get :index, params: {
        q: "art",
        f: { format: ["Book"], unexpected_facet: ["ignored"] },
        range: { lc_classification: { begin: "A", end: "Z", unexpected: "ignored" } },
        clause: { "0" => { field: "title", query: "art", match: "contains", unexpected: "ignored" } },
        operator: { q_1: "contains", unexpected: "ignored" },
        unexpected: "ignored"
      }

      expect(controller.params["q"]).to eq("art")
      expect(controller.params["f"].to_h).to eq("format" => ["Book"])
      expect(controller.params["range"].to_h).to eq(
        "lc_classification" => { "begin" => "A", "end" => "Z" }
      )
      expect(controller.params["clause"]["0"].to_h).to eq(
        "field" => "title",
        "query" => "art",
        "match" => "contains"
      )
      expect(controller.params).not_to have_key("unexpected")
      expect(controller.params["f"]).not_to have_key("unexpected_facet")
      expect(controller.params["operator"]).not_to have_key("unexpected")
    end
  end

  describe "advanced search" do
    it "redirects empty advanced searches back to the form with a message" do
      get :index, params: {
        search_field: "advanced",
        f_1: "all_fields",
        f_2: "all_fields",
        q_1: "",
        q_2: "",
        range: {
          pub_date_sort: { begin: "", end: "" },
          lc_classification: { begin: "", end: "" }
        }
      }

      expect(response).to redirect_to(action: :advanced_search)
      expect(flash[:empty_search]).to eq(I18n.t("blacklight.advanced_search.empty_search"))
    end

    context "when rendering the blank form" do
      let(:empty_advanced_search_response) do
        {
          "responseHeader" => { "params" => {} },
          "response" => { "numFound" => 0, "start" => 0, "docs" => [] },
          "facet_counts" => {
            "facet_queries" => {},
            "facet_fields" => {},
            "facet_dates" => {},
            "facet_ranges" => {}
          }
        }.to_json
      end

      before do
        allow(Rails.cache).to receive(:fetch).and_return(empty_advanced_search_response)
      end

      it "uses the cache for an empty advanced search form" do
        get :advanced_search, params: {}

        expect(response).to have_http_status(:ok)
        expect(Rails.cache).to have_received(:fetch).with(
          "advanced_search_form_empty_raw_response",
          expires_in: 8.hours
        )
      end

      it "uses the cache when empty form parameters are present" do
        get :advanced_search, params: {
          search_field: "advanced",
          f_1: "all_fields",
          f_2: "all_fields",
          q_1: "",
          q_2: "",
          range: {
            pub_date_sort: { begin: "", end: "" },
            lc_classification: { begin: "", end: "" }
          }
        }

        expect(response).to have_http_status(:ok)
        expect(Rails.cache).to have_received(:fetch).with(
          "advanced_search_form_empty_raw_response",
          expires_in: 8.hours
        )
      end

      it "uses the cache when blank query parameters are present" do
        get :advanced_search, params: { q: "", search_field: "all_fields" }

        expect(response).to have_http_status(:ok)
        expect(Rails.cache).to have_received(:fetch).with(
          "advanced_search_form_empty_raw_response",
          expires_in: 8.hours
        )
      end

      it "does not use the empty form cache for a search with arguments" do
        get :advanced_search, params: { q: "coffee" }

        expect(response).to have_http_status(:ok)
        expect(Rails.cache).not_to have_received(:fetch)
      end
    end

    it "doesn't error on empty search fields (example 1)" do
      expect {
        get :index, params: { search_field: "advanced", f_1: "all_fields", f_2: "all_fields", f_3: "all_fields",
                              op_1: "AND", operator: { q_1: "contains", q_2: "contains", q_3: "is" } }
        expect(response).to redirect_to(action: :advanced_search)
      }.to_not raise_error
    end

    it "doesn't error on empty search fields (example 2)" do
      expect {
        get :index, params: { search_field: "advanced", f_1: "all_fields", f_2: "creator_t", f_3: "all_fields",
                              op_1: "AND", op_2: "AND", operator: { q_1: "contains", q_2: "contains", q_3: "is" },
                              q_1: ". Research methods in psychology", q_2: "Morling", q_3: "" }
        expect(response.code).to eq "200"
      }.to_not raise_error
    end
  end

  describe "empty basic search caching" do
    let(:cached_response) do
      {
        "responseHeader" => { "params" => {} },
        "response" => { "numFound" => 0, "start" => 0, "docs" => [] },
        "facet_counts" => {
          "facet_queries" => {},
          "facet_fields" => {},
          "facet_dates" => {},
          "facet_ranges" => {}
        }
      }.to_json
    end
    let(:cached_search_service) do
      described_class::CachedEmptyBasicSearchService.new(search_service, controller)
    end

    it "uses a cached response without calling the search service" do
      allow(Rails.cache).to receive(:fetch).and_return(cached_response)
      expect(search_service).not_to receive(:search_results)

      expect(cached_search_service.search_results).to be_a(Blacklight::Solr::Response)
    end

    it "populates the cache on a miss" do
      solr_response = instance_double(Blacklight::Solr::Response, to_json: cached_response)
      allow(search_service).to receive(:search_results).and_return([solr_response, []])
      allow(Rails.cache).to receive(:fetch).and_wrap_original do |_original, *_args, &block|
        block.call
      end

      expect(cached_search_service.search_results).to be_a(Blacklight::Solr::Response)
      expect(Rails.cache).to have_received(:fetch).with(
        CatalogController::EMPTY_BASIC_SEARCH_CACHE_KEY,
        expires_in: 1.minute
      )
    end

    it "does not treat a POST request as an empty basic search" do
      allow(controller).to receive(:action_name).and_return("index")
      request.set_header("REQUEST_METHOD", "POST")

      expect(controller.send(:empty_basic_search_request?)).to be(false)
    end
  end

  describe CatalogController::QuotedSearchFallbackService do
    let(:catalog_controller) { CatalogController.new }
    let(:exact_response) { instance_double(Blacklight::Solr::Response, total: 0) }
    let(:fallback_response) { instance_double(Blacklight::Solr::Response, total: 1) }
    let(:service) { described_class.new(search_service, catalog_controller) }

    before do
      catalog_controller.blacklight_config.solr_path = "single_quoted_search"
    end

    it "retries with the normal search handler when the exact search is empty" do
      allow(search_service).to receive(:search_results)
        .and_return([ exact_response, [] ], [ fallback_response, [] ])

      expect(service.search_results).to eq([ fallback_response, [] ])
      expect(search_service).to have_received(:search_results).twice
      expect(catalog_controller.blacklight_config.solr_path).to eq("single_quoted_search")
    end

    it "does not retry when the exact search returns results" do
      allow(exact_response).to receive(:total).and_return(1)
      allow(search_service).to receive(:search_results).and_return([ exact_response, [] ])

      expect(service.search_results).to eq([ exact_response, [] ])
      expect(search_service).to have_received(:search_results).once
    end
  end

  describe "index page with no user params" do
    render_views

    it "does not send :search_results to the search_service" do
      allow(controller).to receive(:search_service).and_return(search_service)
      expect(search_service).to_not receive(:search_results)
      get :index
      expect(response).to render_template("catalog/_home")
      expect(response).not_to render_template("catalog/_search_results")
    end
  end

  describe "deciding to render or not to render lc classification fields on index" do
    render_views

    it "does not show the lc classification field by default" do
      get :index, params: { q: "art" }
      expect(response.body).not_to include "blacklight-lc_call_number_display"
    end

    it "shows the lc classification field when the lc range param is present" do
      get :index, params: { q: "art" , range: { lc_classification: { begin: "A", end: "Z" } } }
      expect(response.body).to include "blacklight-lc_call_number_display"
    end

    it "shows the lc classification field when the lc facet param is present" do
      get :index, params: { q: "art" , f: { lc_outer_facet: ["N - Fine Arts"] } }
      expect(response.body).to include "blacklight-lc_call_number_display"
    end

    it "shows the lc classification field when the lc sort param is present" do
      get :index, params: { q: "art" , sort: { lc_call_number_sort: true } }
      expect(response.body).to include "blacklight-lc_call_number_display"
    end
  end

  describe "before_action get_manifold_alerts" do
    context ":show action" do
      it "sets @manifold_alerts_thread" do
        get :show, params: { id: doc_id }
        expect(controller.instance_variable_get("@manifold_alerts_thread")).to be_kind_of(Thread)
      end
    end

    context ":index action" do
      it "sets @manifold_alerts_thread" do
        get :index, params: { q: "art" }
        expect(controller.instance_variable_get("@manifold_alerts_thread")).to be_kind_of(Thread)
      end
    end
  end

  describe "before_action override_solr_path " do
    context ":show action" do
      it "does not override the blacklight_config solr_path" do
        get :show, params: { id: doc_id }  rescue Blacklight::Exceptions::RecordNotFound

        expect(assigns(:blacklight_config).solr_path).to eq("search")
      end
    end

    context ":index action and quoted single term search (double quoted)" do
      it "overrides the blacklight_config solr_path" do
        get :index, params: { q: '"art"' }
        expect(assigns(:blacklight_config).solr_path).to eq("single_quoted_search")
      end
    end

    context ":index action and quoted single term search (single quoted)" do
      it "overrides the blacklight_config solr_path" do
        get :index, params: { q: "'art'" }
        expect(assigns(:blacklight_config).solr_path).to eq("single_quoted_search")
      end
    end

    context ":index action and non-quoted single term search" do
      it "overrides the blacklight_config solr_path" do
        get :index, params: { q: "art" }
        expect(assigns(:blacklight_config).solr_path).to eq("search")
      end
    end

    context ":index action and single term with apostrophe" do
      it "overrides the blacklight_config solr_path" do
        get :index, params: { q: "david's" }
        expect(assigns(:blacklight_config).solr_path).to eq("search")
      end
    end

    context ":index action and quoted multiple term search (single quoted)" do
      it "overrides the blacklight_config solr_path" do
        get :index, params: { q: "'art school'" }
        expect(assigns(:blacklight_config).solr_path).to eq("single_quoted_search")
      end
    end

    context ":index action and quoted multiple term search (double quoted)" do
      it "overrides the blacklight_config solr_path" do
        get :index, params: { q: "\"art school\"" }
        expect(assigns(:blacklight_config).solr_path).to eq("single_quoted_search")
      end
    end

    context ":index action and non-quoted multiple term search" do
      it "does not override the blacklight_config solr_path" do
        get :index, params: { q: "art school" }
        expect(assigns(:blacklight_config).solr_path).to eq("search")
      end
    end
  end

  describe "facet bot challenge" do
    it "does not invoke the bot challenge guard when the facet challenge is disabled" do
      allow(Flipflop).to receive(:facet_bot_challenge?).and_return(false)
      allow(controller).to receive(:current_user).and_return(nil)

      expect(BotChallengePage::BotChallengePageController)
        .not_to receive(:bot_challenge_guard_action)

      get :facet, params: { id: "creator_facet" }
    end

    it "invokes the bot challenge guard for an anonymous facet request" do
      allow(Flipflop).to receive(:facet_bot_challenge?).and_return(true)
      allow(controller).to receive(:current_user).and_return(nil)

      expect(BotChallengePage::BotChallengePageController)
        .to receive(:bot_challenge_guard_action)
        .with(controller) do |challenged_controller|
          challenged_controller.head :forbidden
        end

      get :facet, params: { id: "creator_facet" }
    end

    it "does not invoke the bot challenge guard for an authenticated user" do
      user = instance_double(User, guest?: false)

      allow(Flipflop).to receive(:facet_bot_challenge?).and_return(true)
      allow(controller).to receive(:current_user).and_return(user)

      expect(BotChallengePage::BotChallengePageController)
        .not_to receive(:bot_challenge_guard_action)

      get :facet, params: { id: "creator_facet" }
    end

    it "does not invoke the bot challenge guard for a facet fetch request" do
      allow(Flipflop).to receive(:facet_bot_challenge?).and_return(true)
      allow(controller).to receive(:current_user).and_return(nil)

      request.headers["Sec-Fetch-Dest"] = "empty"

      expect(BotChallengePage::BotChallengePageController)
        .not_to receive(:bot_challenge_guard_action)

      get :facet, params: { id: "creator_facet" }
    end
  end
end
