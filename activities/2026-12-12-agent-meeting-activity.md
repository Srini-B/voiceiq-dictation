# 2026-12-12 · Local meeting access history

Both meeting routes and MCP tools write the same four fields. A closed list
of tool names keeps caller text out of the file. Blocked MCP requests use
a generic label because reading the body would move parsing ahead of authentication.

The server owns one log across key changes. Writes and clearing run on the
same serial queue so an earlier write cannot undo a clear. Tests call AgentAPI
with temporary storage and never configure real agents.

On the recreated Mac checkout at 928704f9, disabling logging failed both
new tests. With logging restored, all nine API tests passed. The suite ran
670 tests with one keyboard layout skip and no failures. Both builds passed.
The signed, notarized app showed a result count, a failure and a blocked
request in test mode. Clear Log deleted the file and disabled the button.
Agent access stayed locked off. Agent configuration hashes matched after
restoring build 100 and its settings.
