# Source 2: the pairs chosen

Chosen 2026-12-23 by `RULE.md` from the advisories' summary, description and links, before any fix or code was opened. Ids are GHSA ids without the prefix.

**How line 2 was read**, fixed here before the choosing was done: the advisory states as fact that a sender's input reaches the value. A library flaw that needs the calling program to pass such input ("if an application passes user input") is passed over, and so is a text that names no sender. A library that itself reads the remote side's requests or answers counts.

| # | Category | From | Advisory | Repository |
|---|---|---|---|---|
| P1 | path | rubygems | mhj6-xc86-54m8 | rack/rack |
| P2 | path | rubygems | g65v-27r3-5p6m | guard/guard-livereload |
| P3 | path | rubygems | pxcc-8665-phx8 | lsegal/yard |
| P4 | path | rubygems | 44hj-4m45-frj3 | fluent/fluentd |
| P5 | path | rubygems | hg3h-g7xc-f7vp | ViewComponent/view_component |
| Q1 | SQL | rubygems | jvqq-cvh4-xm37 | decidim/decidim |
| Q2 | SQL | rubygems | v529-vhwc-wfc5 | OpenC3/cosmos |
| Q3 | SQL | rubygems | fwj4-6wgp-mpxm | Katello/katello |
| Q4 | SQL | rubygems | 5qw5-wf2q-f538 | jruby/activerecord-jdbc-adapter |
| Q5 | SQL | rubygems | cxwf-qc32-375f | decidim-ice/decidim-module-decidim_awesome |
| C1 | command | rubygems | hfcp-477w-3wjw | logicminds/rubyipmi |
| C2 | command | rubygems | x485-rhg3-cqr4 | spree/spree |
| C3 | command | rubygems | 9jfq-54vc-9rr2 | theforeman/foreman |
| C4 | command | rubygems | 8qhq-rq4j-8prj | elastic/logstash |
| C5 | command | rubygems | 6xxq-j39w-g3f6 | puppetlabs/puppet |
| S1 | request forgery | rubygems | prq8-7wvh-44qh | ruby-oauth/oauth |
| S2 | request forgery | rubygems | fwcm-636p-68r5 | carrierwaveuploader/carrierwave |
| S3 | request forgery | pip | 94v4-2fvf-ff8p | StevenLooman/async_upnp_client |
| S4 | request forgery | pip | hh7f-fmp2-c679 | davidjurgens/potato |
| S5 | request forgery | pip | 6pm8-6f34-9v3g | flytohub/flyto-core |
| T1 | certificate check | rubygems | ff6c-w6qf-7xqc | premailer/css_parser |
| T2 | certificate check | rubygems | 2qxw-7fmx-gqfm | theforeman/foreman_kubevirt |
| T3 | certificate check | rubygems | m3hq-3qj8-c5fm | fog/fog-kubevirt |
| T4 | certificate check | rubygems | 72qj-48g4-5xgx | jruby/jruby-openssl |
| T5 | certificate check | rubygems | 35j2-p8fh-x966 | elastic/apm-agent-ruby |
| H1 | weak hash | rubygems | 2xgq-q749-89fq | aws/aws-sdk-ruby |
| H2 | weak hash | rubygems | 844m-cpr9-jcmh | discourse/rails_multisite |
| H3 | weak hash | pip | r3cw-c95m-wfh9 | motioneye-project/motioneye |
| H4 | weak hash | pip | 5qmp-p3c4-72qj | mlflow/mlflow |
| H5 | weak hash | pip | vqwp-45wm-r9r5 | streamlit/streamlit |

## Passed over, by the rule line

| Category | Advisory (line) |
|---|---|
| path | 8gmh addressable (2), 7952 mpxj (2), 47m2 rubyzip (2), pmwx activerecord-tenanted (2), 2xmw pagy (2) |
| SQL | none before the fifth |
| command | vp3w OpenC3 (5), mqcp thor (2, withdrawn), 6qjf job-iteration (2), 2c47 ejson2env (2), 8832 discordrb (2), 9fh3 pdf_info (2), 88cv arr-pm (2), qpqw awesome_spawn (2), 4fvg docsplit (2) |
| request forgery, rubygems | c7j3 addressable (2), v995 nokogiri (2), 2g9c decidim (4), 9pmc css_parser (2), 72f5 fluentd (5), 5rv5 faraday (2), 33mh faraday (2), hm5p httparty (2), f3qm decidim (5), vx6p camaleon (4), vx9g gibbon (4) |
| certificate check | xgv7 jruby-openssl (5) |
| weak hash | v6j3 rack (5), 8w9h orjson (3: no fix), 3hh9 LMCache (3: the fix is not merged), xfqj GPTCache (3: the fix is not merged) |
