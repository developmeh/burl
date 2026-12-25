require "./spec_helper"
require "../src/burl/serve/web"

# What the browser's "Send a .burl back" form shows while it works and
# when the host says no (plan 411 backlog, SERVEPUSHSPINNER). The page used
# to be a native form post: nothing showed during the upload, and a
# refusal -- a plain-text body -- replaced the page with bare text.
#
# The behaviour runs in the browser, which no spec here has, so these
# examples hold the page's parts to the contract the script depends on:
# the form it enhances, the words it shows, and that it only enhances.
# The wording is REVIEW 1316 item 2's, and moves with Paul's answer.
describe Burl::Serve::Web do
  home = Burl::Serve::Web.home_page("notes.burl")

  it "enhances the receive form rather than replacing it" do
    home.should contain(%(<form method="post" action="/receive" enctype="multipart/form-data" class="burl-receive">))
    home.should contain("form.burl-receive")
  end

  it "shows a sending state from the submit until the host answers" do
    home.should contain("sending...")
    home.should contain("burl-sending")
  end

  it "shows a refusal in place, with the host's own sentence" do
    home.should contain("Rejected by this host: ")
    home.should contain("This host answered: ")
    home.should contain("No answer from this host: it may not have received it. Check the host before sending again.")
  end

  # Absence control: the code-entry page and the result page carry no
  # script, so the enhancement is the home page's alone.
  it "adds no script to the other pages" do
    Burl::Serve::Web.login_page.should_not contain("<script")
    Burl::Serve::Web.login_page("wrong").should_not contain("<script")
  end

  it "gives the code form, the waiting page and the result page a policy that runs no script" do
    nothing = Burl::Import::Result.new(import_id: nil, merged_root: nil, conflict_count: 0, nothing_to_do: true, detail: "nothing new")
    pages = [Burl::Serve::Web.login_page, Burl::Serve::Web.login_page("wrong"),
             Burl::Serve::Web.sign_in_waiting_page("notes.burl", "host", "three small words"),
             Burl::Serve::Web.receive_result_page(nothing)]
    pages.each { |page| page.should contain(%(<meta http-equiv="Content-Security-Policy" content="script-src 'none'">)) }
    home.should_not contain("Content-Security-Policy")
  end
end
