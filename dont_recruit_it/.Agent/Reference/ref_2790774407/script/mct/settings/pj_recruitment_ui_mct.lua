if not get_mct then return end
local mct = get_mct()

local mct_mod = mct:register_mod("pj_recruitment_ui")
mct_mod:set_title("High Resolution UI Improvements")
mct_mod:set_author("Prop Joe")
mct_mod:set_description("UI Tweaks for above 1080p")

local option = mct_mod:add_new_option("pj_recruitment_ui_recruitment_panel_resizing_adjustment", "slider")
option:slider_set_min_max(-2000, 2000)
option:slider_set_step_size(25)
option:set_default_value(0)
option:set_text("Adjust Recruitment UI Width")
option:set_tooltip_text("Adjust the width of the unit recruitment panel. If you have issues due to your UI scaling or just want a different size.")

local option = mct_mod:add_new_option("pj_recruitment_ui_dont_resize_diplomacy", "checkbox")
option:set_default_value(false)
option:set_text("Don't Resize Diplomacy Panel")
option:set_tooltip_text("By default the diplomacy panel gets resized, enable this option to turn that behaviour off."
	.."\nIF DISABLING MID-GAME IT WON'T ACTUALLY DISABLE UNTIL YOU LOAD A SAVE")

local option = mct_mod:add_new_option("pj_recruitment_ui_diplomacy_panel_resizing_adjustment", "slider")
option:slider_set_min_max(-2000, 2000)
option:slider_set_step_size(25)
option:set_default_value(0)
option:set_text("Adjust Diplomacy Panel Height")
option:set_tooltip_text("By default we resize the diplomacy panel to the full screen height. You can adjust this."
	.."\nOnly do this on vertical resolutions above 1080.")

-- mct_mod:add_new_section("pj_recruitment_ui_options_skills_panel", "Resize Skills Panel")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_is_char_skills_resizing_enabled", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Resize Char Skills (Width >1920)")
-- option:set_tooltip_text("Resize the character details panel."
-- 	.."\nOnly do this on horizontal resolutions above 1920.")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_char_skills_resizing_adjustment", "slider")
-- option:slider_set_min_max(-2000, 2000)
-- option:slider_set_step_size(10)
-- option:set_default_value(0)
-- option:set_text("Adjust Resize Char Skills Width")
-- option:set_tooltip_text("By default we resize the char panel to the full screen width. You can adjust this."
-- 	.."\nThis option does nothing if the Resize Char Skills option is not enabled.")

-- mct_mod:add_new_section("pj_recruitment_ui_options_technology_panel", "Resize Technology Panel")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_is_technology_panel_resizing_enabled", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Resize Technology Panel (Width >1920)")
-- option:set_tooltip_text("Resize the technology panel."
-- 	.."\nOnly do this on horizontal resolutions above 1920.")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_technology_panel_resizing_adjustment", "slider")
-- option:slider_set_min_max(-2000, 2000)
-- option:slider_set_step_size(10)
-- option:set_default_value(0)
-- option:set_text("Adjust Technology Panel Width")
-- option:set_tooltip_text("By default we resize the technology panel to the full screen width. You can adjust this."
-- 	.."\nThis option does nothing if the Resize Technology Panel option is not enabled."
-- 	.."\nSome tech trees have background color groups, reload a save for them to correctly realign after adjusting this option.")

-- mct_mod:add_new_section("pj_recruitment_ui_options_battle", "In-Battle Options")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_battle_smaller_unit_info_cards", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Smaller Battle Unit Info Cards")
-- option:set_tooltip_text("Removes the unit description from unit info cards in battle to save some screen real estate. The campaign unit info card is still the same, so you can still get your lore fix there.")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_battle_morale_bars", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Morale Bars")
-- option:set_tooltip_text("Adds morale bars to the unit cards in battle. Note there is a limitation: the bars don't refresh if the unit is way outside of camera view.")

-- mct_mod:add_new_section("pj_recruitment_ui_options_compact_settlement_ui", "Compact Settlement UI")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_compact_settlement_ui_enabled", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Enable")
-- option:set_tooltip_text("Changes the UI under settlement on the campaign map.")

-- local reposition_settlement_ui = mct_mod:add_new_option("pj_recruitment_ui_compact_settlement_ui_reposition_settlement_ui", "checkbox")
-- local show_port = mct_mod:add_new_option("pj_recruitment_ui_compact_settlement_ui_show_port", "checkbox")

-- show_port:set_text("Hide Port Icon")
-- show_port:set_tooltip_text("Hide the settlement port icon.")

-- reposition_settlement_ui:set_text("Reposition the settlement UI")
-- reposition_settlement_ui:set_tooltip_text("Move the settlement UI lower to cover less of the settlement. But this can clip with the terrain on some settlements.")

-- mct_mod:add_new_section("pj_recruitment_ui_options_other", "Other")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_solved_dials_enabled", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Solved Dials of the Old Ones")
-- option:set_tooltip_text("Changes the images in the dials puzzle (the one with the lines and rotating sections) so the images are rotated and the lines match.")

-- local option = mct_mod:add_new_option("pj_recruitment_ui_hide_laboratory_icon", "checkbox")
-- option:set_default_value(false)
-- option:set_text("Hide Laboratory Icon")
-- option:set_tooltip_text("Hide the laboratory icon on the top left in Laboratory custom battles.")
