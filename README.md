# Library Search

Library Search is a [Blacklight](https://projectblacklight.org/) project at Temple University Libraries for the discovery of library resources. See https://librarysearch.temple.edu/ for our production site.

The first phase of this project (i.e. TUL "Catalog on Blacklight") focused on search for our catalog records and fulfillment integration with our ILS, Alma. It now also includes a bento style discovery layer for: Primo Central Index article records, Springshare A-Z database records,  [library website content],(https://github.com/tulibraries/manifold), LibGuides, and an integration with contentDM to display relevant search results from our digitized collections.


The following repositories are also critical components for Solr indexing and other integrations in the Library Search:
* Processing pipeline: https://github.com/tulibraries/cob_datapipeline
* Catalog: https://github.com/tulibraries/cob_index, https://github.com/tulibraries/tul_cob-catalog-solr
* A-Z databases: https://github.com/tulibraries/cob_az_index, https://github.com/tulibraries/tul_cob-az-solr
* Web content: https://github.com/tulibraries/cob_web_index, https://github.com/tulibraries/tul_cob-web-solr
* Article index: https://github.com/tulibraries/primo
* Alma client: https://github.com/tulibraries/alma_rb


[![View performance data on Skylight](https://badges.skylight.io/status/UMsaUKxxdxMC.svg)](https://oss.skylight.io/app/applications/UMsaUKxxdxMC)
[![Coverage Status](https://coveralls.io/repos/github/tulibraries/tul_cob/badge.svg?branch=main&kill_cache=1)](https://coveralls.io/github/tulibraries/tul_cob?branch=main&kill_cache=1)

## Getting started


### Install the Application
This only needs to happen the first time.

```bash
git clone git@github.com:tulibraries/tul_cob
cd tul_cob
bundle install
cp config/secrets.yml.example config/secrets.yml
```

We also need to configure the application with API settings for development work on the Bento box or User account. Start by copying the example API config file.

```bash
cp config/apis.yml.example config/apis.yml
```

Then edit it adding in the API keys for our application specified in our Ex Libris Developer Network.

```bash
bundle exec rails db:migrate
```

Also, Library Search restricts access to the Flipflop dashboard using an email allowlist defined in config/flipflop.yml.

Copy the example configuration:

`cp config/flipflop.yml.example config/flipflop.yml`

Configure the email addresses that should be allowed to access /flipflop:

```yaml
default: &default
  allowed_emails: []

development:
  <<: *default
  allowed_emails:
    - your.name@temple.edu

test:
  <<: *default
  allowed_emails:
    - authorized.user@example.edu

production:
  <<: *default
  allowed_emails: []
```

**Important**: YAML merge keys (`<<: *default`) do not merge arrays. If an environment defines allowed_emails, it replaces the value inherited from default. For example:

```yaml
default:
  allowed_emails:
    - user@example.edu

development:
  <<: *default
  allowed_emails: []
```

results in an empty allowlist for the development environment.

The production allowlist should be managed through deployment configuration (for example, HashiVault or other configuration management) rather than committed to the repository.

Entries in the allowlist must match the email address returned by Temple SAML authentication (the same email address used for Alma access). To determine the correct value, use Alma → Find and Manage Users and copy the user's email address from their Alma account.

### Start the Application for Development

We need to run the Solr stack and the Rails app with the Sass watcher.

* In the first terminal window, start solr. Note: Make sure the SOLR_URL environment variable is set properly.
There is an example in the .env file.

```bash
git clone https://github.com/tulibraries/ansible-playbook-solrcloud.git
cd ansible-playbook-solrcloud
make up-lite
```

* In the second terminal window, start the Rails app and dartsass watcher

```bash
bin/dev
```

* Create a local user, if needed, for auth related work

  ```bash
  bundle exec rails runner "User.new(email: 'email@domain.edu', password: 'password_of_choice', admin: 1).save!"
  ```

### Start the Application using Docker as an alternative

If Docker is available, we defined a Makefile with many useful commands.

* To start the dockerized app, run ```make up```
* To stop the dockerized app, run ```make down```
* To restart the app, run ```make restart```
* To enter into the app container, run ```make tty-app```
* To enter into the solr container, run ```make tty-solr```
* To run the linter, run ```make lint```
* To run the Ruby tests, run ```make test```
  * JavaScript feature specs use Cuprite with headless Chrome or Chromium. Install Google Chrome locally, or run `make add-testing-deps` for the Docker app container. ChromeDriver is not required.
* To run Javascript tests, run ```make test-js```
* To load sample data, run ```DO_INGEST=yes make up``` or ```make load-data```
* To reload solr configs, run ```make reload-configs```
* To attatch to the running app container (good for debugging) ```make attach```
* The supported application Dockerfile is `.docker/app/Dockerfile`.
* To build the production image: ```make build PLATFORM=arm64 BASE_IMAGE=ruby:<version>```
  * `PLATFORM=x86_64` by default
  * `BASE_IMAGE=harbor.k8s.temple.edu/library/ruby:4.0-alpine` by default
* To deploy prod image: ```make deploy VERSION=x```  VERSION=latest by default
* To run the security check on the image: ```make scan``` depends on trivy (brew install aquasecurity/trivy/trivy)
* To run a shell with image: ```make shell```

#### Platform Considerations
If building a docker image on m1/arm64 chip set PLATFORM env to PLATFORM=arm64 so that docker pulls an arm64 image compatible with your system.


### Preparing Alma Data

For the MARCXML sample data that has been generated by Alma and exported by FTP, it needs to be processed before committing it to the sample_data folder:

```bash

./bin/massage.sh sample_data/alma_bibs.xml

```

### Ingest the sample Alma data with Traject

Now you are ready to ingest:

The simplest way to ingest a marc data file into your local solr is with the `ingest` rails task. This command can take either a local path, or a url by appending .xml to a catalog record's page url.

```bash
bundle exec cob_index ingest sample_data/alma_bibs.xml

bundle exec cob_index ingest https://librarysearch.temple.edu/catalog/<mms_id>.xml
```

If you need to ingest a file multiple times locally and not have it rejected by SOLR do to update_date you can set `SOLR_DISABLE_UPDATE_DATE_CHECK=yes`:

```bash
SOLR_DISABLE_UPDATE_DATE_CHECK=yes bundle exec cob_index ingest spec/fixtures/purchase_online_bibs.xml
```

Under the hood, that command uses [traject](https://github.com/traject/traject), with hard coded defaults. If you need to override a default to ingest your data, You can call traject directly:

```bash
bundle exec traject -s solr.url=http://somehere/solr -c lib/traject/indexer_config.rb sample_data/alma_bibs.xml
```

If using docker, then ingest using `docker-compose exec app traject -c app/models/traject_indexer.rb sample_data/alma_bibs.xml`.

  You can also have it ingest a few thousand sample records by setting the
  `DO_INGEST` environment variable to yes. For example:

```bash
# Load sample data into Solr
DO_INGEST=y bundle exec rails tul_cob:solr:load_fixtures
```

### Ingesting URLs
Additionally, you can now use `bin/ingest.rb`. This is a ruby executable that
works on both files and URLs. So now, if you want to quickly ingest a marc xml
record from production, you can run something like:

```bash
bin/ingest.rb http://example.com/catalog/foo.xml
```

### Ingest AZ Database data
AZ Database fixture data is loaded automatically when you run
`bundle exec rails tul_cob:solr:load_fixtures`. If you want to ingest a single file or URL, use `bundle exec cob_az_index ingest $path_to_file_or_url`.

Note: If you make an update to cob_az_index, you will need to run `bundle update cob_az_index` locally.

### Ingest web content data
Web content fixture data is loaded automatically when you run `bundle exec rails tul_cob:solr:load_fixtures`. If you want to ingest a single file or URL,
use `bundle exec cob_web_index ingest $path_to_file_or_url`.

Note: If you make an update to cob_web_index, you will need to run `bundle update cob_web_index` locally.

## Running the Tests

`bundle exec rails ci` will ingest the test records, and run your test suite.

`bundle exec rspec` assuming you already have the test records in your test solr.

JavaScript feature specs (`js: true`) use Cuprite (configured in `spec/rails_helper.rb`). Install Google Chrome or Chromium before running them; Cuprite discovers the browser automatically. For a browser in a nonstandard location, set `BROWSER_PATH=/absolute/path/to/browser` when running RSpec. CI and `make add-testing-deps` install Chromium without ChromeDriver.

Run `bundle exec rspec --tag js` to check only the JavaScript feature specs.

To watch a JS spec run in a visible browser, turn off headless mode and optionally slow each step down (in seconds):

```sh
HEADLESS=false SLOWMO=0.5 bundle exec rspec spec/features/advanced_search_spec.rb
```

When a JS feature spec fails, a screenshot is saved to `tmp/capybara/`. In CI, these are uploaded as the `capybara-screenshots` artifact on failed runs.

`bundle exec rubocop` to run the trails linter, use the -A flag to autocorrect autocorrectables.
