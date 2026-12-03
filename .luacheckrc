std = "lua51"
max_line_length = 120
self = false  -- methods often ignore self

files["addon/Stormglass"] = {
    globals = {
        "Stormglass",
        "StormglassDB",
        "StormglassCharDB",
        "Stormglass_OnCompartmentClick",
        "Stormglass_OnCompartmentEnter",
        "Stormglass_OnCompartmentLeave",
        "SLASH_STORMGLASS1",
        "SLASH_STORMGLASS2",
        "SlashCmdList",
    },
    read_globals = {
        "AbbreviateLargeNumbers",
        "AbbreviateNumbers",
        "C_AddOns",
        "C_CVar",
        "C_DamageMeter",
        "C_Spell",
        "C_Timer",
        "CreateFrame",
        "Enum",
        "EventRegistry",
        "GameTooltip",
        "GamepadMode", -- sg:forever-only
        "GetInstanceInfo",
        "GetClassAtlas",
        "GetServerTime",
        "GetThreatStatusColor",
        "GetNumGroupMembers",
        "GetNumSubgroupMembers",
        "InCombatLockdown",
        "IsInGroup",
        "IsInRaid",
        "issecretvalue",
        "MinimalSliderWithSteppersMixin",
        "PlaySound",
        "RAID_CLASS_COLORS",
        "Settings",
        "SetPortraitTexture",
        "SOUNDKIT",
        "UIParent",
        "UnitAffectingCombat",
        "UnitCanAttack",
        "UnitClass",
        "UnitDetailedThreatSituation",
        "UnitExists",
        "UnitGroupRolesAssigned",
        "UnitGUID",
        "UnitIsUnit",
        "UnitName",
        "wipe",
    },
}

files["addon/tests"] = {
    globals = { "_G" },
    read_globals = { "StormglassWindow", "StormglassThreat" },
}
