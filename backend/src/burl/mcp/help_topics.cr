# `burl_help`: the long material burl-mcp used to put in its tool
# descriptions, read on demand (plan 1689, Paul, 2026-11-23: "The MCP is
# rather large are the context descriptions the right shape?").
#
# A description is read every turn by every client, to choose a tool; the
# rules for using one well are read once the tool is chosen. This moves the
# second kind here, one topic per family of tools, and each trimmed
# description names its topic. Nothing here is a second source of truth for
# a result's own shape: a result says what it holds, and a refusal says why
# it refused. This says what a caller should do with them.
#
# A topic is plain text, not JSON, because a model reads it and nothing
# parses it. `burl_help` with no topic lists the topics, so a client never
# has to guess one.
#
# The topic text itself is under `mcp/help/`, four files of at most 500
# lines each, because a heredoc counts as code to the file-size rule.
# This file and that directory sit outside `tools/`, whose section count
# `layering-check.sh` pins.
require "./help/reading_editing"
require "./help/tasks"
require "./help/search_notebook"
require "./help/task_writes_details"

module Burl
  module MCP
    class Tools
      # Topic name => the text the topic answers with. Insertion order is
      # the order `burl_help` lists them in.
      HELP_TOPICS = HelpText::READING_EDITING
        .merge(HelpText::TASKS)
        .merge(HelpText::SEARCH_NOTEBOOK)
        .merge(HelpText::TASK_WRITES_DETAILS)

      # What `burl_help` with no topic answers, and what it prefixes to an
      # unknown topic's refusal.
      private def help_index : String
        HELP_TOPICS.keys.join(", ")
      end

      private def help(args : JSON::Any) : String
        topic = arg_s?(args, "topic").try(&.strip.downcase)
        return "burl_help topics: #{help_index}. Call it again with one as `topic`." if topic.nil? || topic.empty?
        HELP_TOPICS[topic]? || raise ToolFailure.new("no help topic #{topic.inspect}; the topics are: #{help_index}")
      end
    end
  end
end
