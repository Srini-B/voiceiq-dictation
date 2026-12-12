# 2026-12-12 · Local meeting access history

Both meeting routes and MCP tools write the same four fields. A closed list
of tool names keeps caller text out of the file. Blocked MCP requests use
a generic label because reading the body would move parsing ahead of authentication.

The server owns one log across key changes. Writes and clearing run on the
same serial queue so an earlier write cannot undo a clear. Tests call AgentAPI
with temporary storage and never configure real agents.
