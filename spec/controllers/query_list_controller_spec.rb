# frozen_string_literal: true

require "rails_helper"

RSpec.describe QueryListController, type: :controller do

  describe "anonymous bot challenge behavior" do
    around do |example|
      config = BotChallengePage::BotChallengePageController.bot_challenge_config
      original_enabled = config.enabled

      config.enabled = true
      example.run
    ensure
      config.enabled = original_enabled
    end

    before do
      allow(Flipflop).to receive(:bot_challenge?).and_return(true)
    end

    it "returns the bot challenge for a direct request" do
      get :show, params: { q: "test" }

      expect(response).to have_http_status(:forbidden)
    end

    it "allows requests from the query list controller" do
      request.headers["X-Query-List-Fetch"] = "true"

      get :show, params: { q: "test" }

      expect(response).to have_http_status(:ok)
    end
  end

  describe "show action" do
    it "sets the @docs params" do
      get :show, params: { q: "test" }
      expect(controller.instance_variable_get("@docs")).to be_a_kind_of(Array)
    end

    context "footer_field param present" do
      it "sets the @footer_field instance variable" do
        get :show, params: { q: "test", footer_field: "foo" }
        expect(controller.instance_variable_get("@footer_field")).to eq("foo")
      end
    end
  end
end
