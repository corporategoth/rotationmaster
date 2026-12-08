-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Rotation Master as each game loads it: the TOC, the real libraries and class module, the login events and the main
-- window, on that edition's API surface (WoW Addon Tester, vendored in tests/wow-addon-tester).
local spec = require("wow-addon-tester")

-- ThreatClassic-1.0 embeds AceComm-3.0 and AceBucket-3.0, which Rotation Master does not ship: on Era it fails to
-- load unless another add-on brought them. Remove this when that is fixed; the test then asks for no errors at all.
local KNOWN = { era = "Cannot find a library instance of \"AceComm-3.0\"" }

local TABS = {
    "General", "Preview", "Metrics", "Conditions", "Functions", "Effects", "Item Sets", "Announces", "Profiles",
    "Integrations", "Rotations"
}

local function started(edition)
    local wow = spec.client({ edition = edition, every_spell = true })
    wow.expectErrors = true
    wow:addon_path("Modules")
    wow:load_addon(".", { name = "RotationMaster" })
    wow:login()
    wow:advance(2)
    return wow
end

local function unexpected(wow, edition)
    local out = {}

    for _, message in ipairs(wow.errors) do
        if not (KNOWN[edition] and message:find(KNOWN[edition], 1, true)) then
            out[#out + 1] = message:sub(1, 600)
        end
    end

    return out
end

for _, edition in ipairs({ "retail", "forever", "mists", "tbc", "era" }) do
    describe("Rotation Master on " .. edition, function()
        it("loads and logs in without a Lua error", function()
            local wow = started(edition)
            expect(unexpected(wow, edition)):to_equal({})

            -- The known error must still be there, or its exemption would hide the next one like it.
            if KNOWN[edition] then
                expect(table.concat(wow.errors, "\n")):to_contain(KNOWN[edition])
            end
        end)

        it("opens its window and every page of it", function()
            local wow = started(edition)
            wow:slash("/rm config")
            wow:advance(1)
            expect(wow:texts()):to_contain("Rotation Master")

            for _, tab in ipairs(TABS) do
                wow:click(tab)
                wow:advance(1)
                -- Each page shows its own heading ("Name · what it is for"), so a dead tab cannot pass.
                local heading

                for _, text in ipairs(wow:texts()) do
                    if text:find(" · ", 1, true) then
                        heading = text
                        break
                    end
                end

                expect(heading):to_match("^" .. tab .. " ")
                expect(unexpected(wow, edition)):to_equal({})
            end
        end)
    end)
end
