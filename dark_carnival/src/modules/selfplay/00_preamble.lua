-- Act 2 self-play: plays the run on its own. Fights with the shared fight module (dc_fight), levels
-- spells, works the airlock list (event NPCs, door prize, shop, chest, plates) and heads backstage
-- when told to. NPC choices come from the Build Helper (dc_build publishes its pick).
local selfplay = {}

local fight = __require("assets.dc_fight")
local net = __require("assets.dc_net")
local HERO_PLAN = __require("assets.dc_hero_plan")
local STATS = __require("assets.dc_stats")
local PAGES = __require("assets.dc_menu")
local shared = __require("assets.dc_shared")
local threat = fight.threat
local RUNLOG = __require("assets.dc_runlog")

