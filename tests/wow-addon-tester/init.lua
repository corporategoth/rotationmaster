-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- The library's entry point: require("wow-addon-tester").
local source = debug.getinfo(1, "S").source:sub(2)
local root = source:match("^(.*)/[^/]*$") or "."
local make = assert(loadfile(root .. "/client.lua"))(root)

local spec = { root = root, editions = make.editions, surface = make.surface, clients = {} }

-- A fresh fake game. options: edition = "retail" | "forever" | "mists" | "tbc" | "era" (required), strict, locale.
function spec.client(options)
  local client = make.new(options)
  spec.clients[#spec.clients + 1] = client
  return client
end

-- Defaults for every client made from now on: function(client). A test file's are forgotten with the file.
function spec.setup(fn) make.setups[#make.setups + 1] = fn end
function spec.reset_setups()
  for i = #make.setups, 1, -1 do make.setups[i] = nil end
end

return spec
