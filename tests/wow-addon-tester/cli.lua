-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- The test runner: wow-addon-tester [options] [files or folders]. Test files are *_spec.lua and test_*.lua.
-- Exit status: 0 all passed, 1 a test failed, 2 nothing could be run (bad option, missing path, no test matched).
--   --filter TEXT   only tests whose name contains TEXT
--   --json          a machine-readable report on stdout, nothing else
--   --verbose       name every test as it passes
local here = (arg[0]:match("^(.*)/[^/]*$") or ".")
local spec = assert(loadfile(here .. "/init.lua"))()
local E = assert(loadfile(here .. "/expect.lua"))()
package.loaded["wow-addon-tester"] = spec

local USAGE = "usage: wow-addon-tester [--filter TEXT] [--json] [--verbose] [files or folders]\n"
  .. "       wow-addon-tester api <retail|forever|mists|tbc|era> <text>\n"
-- Kept: tests get an os.exit that raises.
local exit = os.exit
local function quit(message)
  io.stderr:write("wow-addon-tester: " .. message .. "\n")
  exit(2)
end

local options, paths = { json = false }, {}
local i = 1
while arg[i] do
  local a = arg[i]
  if a == "--json" then options.json = true
  elseif a == "--verbose" then options.verbose = true
  elseif a == "--filter" then i = i + 1 options.filter = arg[i]
  elseif a == "--help" or a == "-h" then io.write(USAGE) exit(0)
  elseif a:sub(1, 1) == "-" then quit("unknown option " .. a .. "\n" .. USAGE)
  else paths[#paths + 1] = a end
  i = i + 1
end
if #paths == 0 then paths = { "tests" } end

local function isTest(path)
  local name = path:match("([^/]+)$")
  return name:match("_spec%.lua$") or name:match("^test_.*%.lua$")
end

local files = {}
for _, path in ipairs(paths) do
  if path:match("%.lua$") then
    files[#files + 1] = path
  else
    local quoted = "'" .. path:gsub("'", "'\\''") .. "'"
    if not os.rename(path, path) then quit("no such path: " .. path) end
    local list = io.popen("find " .. quoted .. " -type f -name '*.lua' 2>/dev/null | LC_ALL=C sort")
    local before = #files
    for file in list:lines() do
      if isTest(file) then files[#files + 1] = file end
    end
    list:close()
    if #files == before then quit("no test files in " .. path) end
  end
end
for _, path in ipairs(files) do
  if not io.open(path) then quit("no such file: " .. path) end
end

local tests, groups = {}, {}
local file

function describe(name, body)
  groups[#groups + 1] = { name = name, before = {}, after = {} }
  body()
  groups[#groups] = nil
end
local top = { before = {}, after = {} }
function before_each(fn) local g = groups[#groups] or top g.before[#g.before + 1] = fn end
function after_each(fn) local g = groups[#groups] or top g.after[#g.after + 1] = fn end
function it(name, body)
  local names, before, after = {}, {}, {}
  local chain = { top }
  for _, g in ipairs(groups) do chain[#chain + 1] = g names[#names + 1] = g.name end
  for _, g in ipairs(chain) do
    for _, fn in ipairs(g.before) do before[#before + 1] = fn end
    for _, fn in ipairs(g.after) do after[#after + 1] = fn end
  end
  names[#names + 1] = name
  tests[#tests + 1] = { name = table.concat(names, " "), body = body, before = before, after = after, file = file }
end
test = it
expect = E.expect

local failures, passed, matched = {}, 0, 0
local out = options.json and function() end or function(line) io.write(line, "\n") end

-- A test that ends the process would end the run, unreported.
os.exit = function() error("a test (or the code it ran) called os.exit", 2) end

-- Lua errors the add-ons raised since `seen`, from every client of this file (some are made outside any test).
local function raised(seen)
  local found
  for _, client in ipairs(spec.clients) do
    local from = (seen[client] or 0) + 1
    if not client.expectErrors and #client.errors >= from then found = found or client.errors[from] end
    seen[client] = #client.errors
  end
  return found
end

for _, path in ipairs(files) do
  file, tests, groups, top = path, {}, {}, { before = {}, after = {} }
  spec.clients = {}
  spec.reset_setups()
  -- A setup.lua beside the tests holds the project's own defaults.
  local shared = (path:match("^(.*)/[^/]*$") or ".") .. "/setup.lua"
  local handle = io.open(shared)
  if handle then
    handle:close()
    package.loaded["wow-addon-tester"] = spec
    assert(loadfile(shared))()
  end
  local seen = {}
  local chunk, problem = loadfile(path)
  local ok = chunk ~= nil
  if ok then ok, problem = xpcall(chunk, debug.traceback) end
  local early = raised(seen)
  if ok and early then ok, problem = false, "the add-on raised while the file loaded: " .. early end
  if ok and #tests == 0 then ok, problem = false, "the file defines no tests" end
  if not ok then
    failures[#failures + 1] = { file = path, name = "(loading the file)", message = tostring(problem) }
  end
  local made = #spec.clients
  for _, case in ipairs(tests) do
    if not options.filter or case.name:find(options.filter, 1, true) then
      matched = matched + 1
      -- Clients of earlier tests are dropped; those the file itself made stay watched.
      for i = #spec.clients, made + 1, -1 do spec.clients[i] = nil end
      raised(seen)
      local good, message = xpcall(function()
        for _, fn in ipairs(case.before) do fn() end
        case.body()
        for _, fn in ipairs(case.after) do fn() end
      end, debug.traceback)
      -- A Lua error the game would have shown fails the test, and explains a failure it caused.
      local addon = raised(seen)
      if addon then
        if good then
          good, message = false, "the add-on raised: " .. addon
        else
          message = message:gsub("\nstack traceback:", "\n(the add-on also raised: "
            .. addon:match("^[^\n]*"):gsub("%%", "%%%%") .. ")\nstack traceback:", 1)
        end
      end
      if good then
        passed = passed + 1
        if options.verbose then out("ok   " .. case.name) end
      else
        failures[#failures + 1] = { file = path, name = case.name, message = tostring(message) }
      end
    end
  end
end
if matched == 0 and #failures == 0 then quit("no test matches " .. tostring(options.filter)) end

local function trimmed(message)
  local first = message:match("^(.-)\nstack traceback:") or message
  local at = message:match("\n%s+([^\n]-_spec%.lua:%d+)") or message:match("\n%s+([^\n]-test_[^\n/]-%.lua:%d+)")
  return first, at
end

if options.json then
  local function str(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
      if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" end
      return string.format("\\u%04x", c:byte())
    end) .. '"'
  end
  local items = {}
  for _, f in ipairs(failures) do
    local message, at = trimmed(f.message)
    items[#items + 1] = string.format('{"file":%s,"name":%s,"message":%s,"at":%s}', str(f.file), str(f.name),
      str(message), at and str(at) or "null")
  end
  io.write(string.format('{"passed":%d,"failed":%d,"failures":[%s]}\n', passed, #failures, table.concat(items, ",")))
else
  for _, f in ipairs(failures) do
    local message, at = trimmed(f.message)
    out("FAIL " .. f.file .. ": " .. f.name)
    out("  " .. message:gsub("\n", "\n  ") .. (at and ("\n  at " .. at) or ""))
  end
  out(passed .. " passed, " .. #failures .. " failed")
end
exit(#failures == 0 and 0 or 1)
