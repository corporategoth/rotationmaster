-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- What each game edition is. `secrets` marks the editions whose combat values can be unreadable.
local E = {
  retail = { project = 1, interface = 120005, version = "12.0.5", build = "66000", expansion = 11, secrets = true,
    suffixes = { "_Mainline", "_Standard" }, game = { "mainline", "standard" } },
  forever = { project = 18, interface = 16001, version = "1.60.1", build = "71309", expansion = 0, secrets = true,
    suffixes = { "_Camelot", "_Forever", "_Mainline" }, game = { "camelot", "mainline" } },
  mists = { project = 19, interface = 50503, version = "5.5.3", build = "66000", expansion = 4,
    suffixes = { "_Mists", "_Classic" }, game = { "mists", "classic" } },
  tbc = { project = 5, interface = 20505, version = "2.5.5", build = "66000", expansion = 1,
    suffixes = { "_TBC", "_BCC", "_Classic" }, game = { "tbc", "classic" } },
  era = { project = 2, interface = 11508, version = "1.15.8", build = "66000", expansion = 0,
    suffixes = { "_Vanilla", "_Classic" }, game = { "vanilla", "classic" } },
}
for name, edition in pairs(E) do edition.name = name end
return E
