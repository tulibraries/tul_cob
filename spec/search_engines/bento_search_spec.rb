# frozen_string_literal: true

require "rails_helper"

RSpec.describe BentoSearch, type: :search_engine do
  let(:search_engine)  { BentoSearch.get_engine("blacklight") }

  let(:search_results) { VCR.use_cassette("bento_search_blacklight") { search_engine.search("james") } }

  let(:expected_fields) { RSpec.configuration.bento_expected_fields }

  describe "Bento Blacklight Search Engine" do
    let (:item) { search_results[0] }

    it "has all the expected fields" do
      expected_fields.each do |field|
        expect(item.send field).not_to be_nil, "expect #{field} to be set."
      end
    end

    it "uses TulStandardDecorator" do
      expect(item.decorator).to eq("TulDecorator")
    end
  end

  describe "#proc_availability_facet_only" do
    let(:controller) { CatalogController.new }
    let(:builder) { SearchBuilder.new(controller) }

    it "does not affect builder.proccessor_chain automatically" do
      expect(builder.processor_chain).to_not include(:availability_facet_only)
    end

    it "Overrides the builder processor_chain" do
      _builder = search_engine.proc_availability_facet_only[builder]
      expect(_builder.processor_chain.last).to eq(:availability_facet_only)
    end
  end

  describe "#build_search_service" do
    let(:config) { SearchController.blacklight_config }
    let(:search_service) { instance_double(Blacklight::SearchService) }
    let(:search_service_class) { class_double(Blacklight::SearchService) }

    before do
      allow(search_engine).to receive(:blacklight_config).and_return(config)
      allow(search_engine).to receive(:search_service_class).and_return(search_service_class)
      allow(search_service_class).to receive(:new).and_return(search_service)
    end

    after do
      config.solr_path = "search"
    end

    it "wraps quoted queries with the quoted search fallback service" do
      service = search_engine.build_search_service(q: '"journaling"')

      expect(service).to be_a(QuotedSearchFallbackService)
    end

    it "uses the normal search service for unquoted queries" do
      service = search_engine.build_search_service(q: "journaling")

      expect(service).to eq(search_service)
    end

    it "uses the normal search service for quoted catalog queries when the fallback is disabled" do
      allow(search_engine).to receive(:quoted_search_fallback?).and_return(false)

      service = search_engine.build_search_service(q: '"journaling"')

      expect(service).to eq(search_service)
    end
  end

  describe "catalog-only quoted search fallback" do
    it "does not apply to database searches" do
      database_engine = BentoSearch.get_engine("databases")

      expect(database_engine.send(:quoted_search_fallback?)).to be(false)
    end

    it "does not apply to library website searches" do
      web_content_engine = BentoSearch.get_engine("library_website")

      expect(web_content_engine.send(:quoted_search_fallback?)).to be(false)
    end
  end
end
