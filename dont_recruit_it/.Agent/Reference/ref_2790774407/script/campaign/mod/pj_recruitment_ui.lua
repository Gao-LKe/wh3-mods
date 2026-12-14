PJ_RECRUITMENT_UI = PJ_RECRUITMENT_UI or {}
local mod = PJ_RECRUITMENT_UI

mod.default_new_width = 1240
mod.recruitment_ui_resizing_adjustment = 0

---@return CA_UIC
local digForComponent = function(startingComponent, componentName, max_depth)
	local function digForComponent_iter(startingComponent, componentName, max_depth, current_depth)
		local childCount = startingComponent:ChildCount()
		for i=0, childCount-1  do
				local child = UIComponent(startingComponent:Find(i))
				if child:Id() == componentName then
						return child
				else
					if not max_depth or current_depth+1 <= max_depth then
						local dugComponent = digForComponent_iter(child, componentName, max_depth, current_depth+1)
						if dugComponent then
								return dugComponent
						end
					end
				end
		end
		return nil
	end

	return digForComponent_iter(startingComponent, componentName, max_depth, 1)
end

---@return CA_UIC
local function find_ui_component_str(starting_comp, str)
	local has_starting_comp = str ~= nil
	if not has_starting_comp then
		str = starting_comp
	end
	local fields = {}
	local pattern = string.format("([^%s]+)", ">")
	string.gsub(str, pattern, function(c)
		c = string.gsub(c, "^%s+", "")
		c = string.gsub(c, "%s+$", "")
		if c ~= "root" then
			fields[#fields+1] = c
		end
	end)
	return find_uicomponent(has_starting_comp and starting_comp or core:get_ui_root(), unpack(fields))
end

local function adjust_recruitment_source(recruitment_source, new_width, isListBox)
    out("pj_ui_updates: checking adjust_recruitment_source: "..recruitment_source:Id())
    local listview = digForComponent(recruitment_source, "listview")
    local list_box = digForComponent(recruitment_source, "list_box")
    local list_clip = digForComponent(recruitment_source, "list_clip")

	if recruitment_source:Width() > 700 then return end

	recruitment_source:SetCanResizeWidth(true)
    if listview and list_box then
		local newBlankListWidth = new_width + 71;
		if isListBox then
			newBlankListWidth = new_width + 41;
		end
        recruitment_source:Resize(newBlankListWidth+66, recruitment_source:Height())

        listview:SetCanResizeWidth(true)
        list_box:SetCanResizeWidth(true)
        list_clip:SetCanResizeWidth(true)

		listview:SetDockOffset(-15, -4)

        listview:Resize(new_width, listview:Height())
        list_clip:Resize(new_width - 34, listview:Height())
		list_box:Resize(new_width, list_box:Height())

        for i=0, list_box:ChildCount() - 1 do
            local comp = UIComponent(list_box:Find(i))
            if comp then
                comp:SetCanResizeWidth(true)
				comp:Resize(81, comp:Height())
				comp:SetCanResizeWidth(false)
            end
        end

		listview:SetCanResizeWidth(false)
        list_box:SetCanResizeWidth(false)
        list_clip:SetCanResizeWidth(false)
    else
        local tx_reason = digForComponent(recruitment_source, "tx_reason")
		if tx_reason then
			tx_reason:SetCanResizeWidth(true)
			tx_reason:Resize(new_width, tx_reason:Height())
		end
		local newBlankListWidth = new_width + 71;
		if isListBox then
			newBlankListWidth = new_width + 41;
		end
		recruitment_source:Resize(newBlankListWidth, recruitment_source:Height())
    end
	recruitment_source:SetCanResizeWidth(false)
end

local function adjust_recruitment_pool_list(recruitment_pool_list, new_width)
    out("pj_ui_updates: adjust_recruitment_pool_list")

    local list_clip = digForComponent(recruitment_pool_list, "list_clip")

	-- This expands the size of the scrollbar.
	-- When the scrollbar is big enough for the box
	-- it will hide.
	list_clip:SetCanResizeWidth(true)
	list_clip:Resize(new_width + 25, list_clip:Height())

	local list_box = digForComponent(list_clip, "list_box", 1)
	list_box:SetCanResizeWidth(true)

	for i=0, list_box:ChildCount()-1 do
		local recruitment_source = UIComponent(list_box:Find(i))
		if recruitment_source then
			adjust_recruitment_source(recruitment_source, new_width, true)
		end
	end

	list_box:SetCanResizeWidth(false)
	list_clip:SetCanResizeWidth(false)
end

local function resize_recruitment_panel()
	local screen_w, screen_h = core:get_screen_resolution()
	if screen_w < 1600 then return end

	local ui_root = core:get_ui_root()
	local recruitment_docker = find_uicomponent(ui_root, "units_panel", "main_units_panel", "recruitment_docker")
	if not recruitment_docker then
		return
	end

	local recruitment_listbox = find_uicomponent(recruitment_docker, "recruitment_options", "recruitment_listbox")
	if not recruitment_listbox then
		return
	end

    -- Factions with more than 2 recruitment sources have a different UI structure.
    -- When there are 3 or more recruitment sources (eg Vampire Coast), then they get added into a list.
    -- To determine what we need to resize we need to check for the presence and visibility of the recruitment_pool_list
    -- component.
	local is_recruitment_pool_list = false;
    local recruitment_pool_list = digForComponent(recruitment_listbox, "recruitment_pool_list")
	local recruitment_pool_list_children = recruitment_pool_list and find_uicomponent(recruitment_pool_list, "list_clip", "list_box")
    if recruitment_pool_list ~= nil and recruitment_pool_list_children:ChildCount() > 0 then
		out("pj_ui_updates: Detected pool list")
		is_recruitment_pool_list = true;
	end

	-- The recruitment_pool_list resizing won't work on 1080p screens at default UI scale.
	-- Seemingly not required anymore
	--[[if screen_h < 1080 and is_recruitment_pool_list then
		return
	end--]]
    
	local new_width = mod.default_new_width + (mod.recruitment_ui_resizing_adjustment or 0)

	local recruitment_options = find_uicomponent(recruitment_docker, "recruitment_options")
	if not recruitment_options then
		return
	end
	recruitment_docker:SetCanResizeWidth(true)
	recruitment_options:SetCanResizeWidth(true)
	recruitment_listbox:SetCanResizeWidth(true)

	local title_docker_width = new_width+60
	local title_docker = find_uicomponent(recruitment_options, "title_docker")
	if title_docker then
		title_docker:SetCanResizeWidth(true)
		title_docker:Resize(title_docker_width, title_docker:Height())
		title_docker:SetCanResizeWidth(false)
		
		-- Align smoke transparency effect.
		-- This also gets separately reszied for allied recruitment
		local panel_smoke_t = find_uicomponent(title_docker, "panel_smoke_t")
		if panel_smoke_t then
			panel_smoke_t:SetCanResizeWidth(true)
			panel_smoke_t:Resize(title_docker_width + 8, panel_smoke_t:Height())
			panel_smoke_t:SetCanResizeWidth(false)
		end
	end

    if is_recruitment_pool_list == true then
        -- We need to unlock the recruitment_pool_list component for resizing.
        -- This is because when we resize the docker it will adjust this component.
        -- This needs to happen BEFORE we do the recruitment_docker resize.
        recruitment_pool_list:SetCanResizeWidth(true)
        recruitment_pool_list:Resize(new_width + 61, recruitment_pool_list:Height())
		recruitment_pool_list:SetCanResizeWidth(false)

		adjust_recruitment_pool_list(recruitment_pool_list, new_width)
    else
		for i=0, recruitment_listbox:ChildCount()-1 do
			local recruitment_source = UIComponent(recruitment_listbox:Find(i))
			if recruitment_source then
				if string.find(recruitment_source:Id(), "_min") == 1 then
					adjust_recruitment_source(recruitment_source, new_width)
					recruitment_source:SetCanResizeWidth(false)
				else
					adjust_recruitment_source(recruitment_source, new_width)
				end
			end
		end
    end

    local mercenary_display = find_uicomponent(recruitment_options, "mercenary_display")
    if mercenary_display
	and mercenary_display:Visible()	then
        local mercenary_display_width = new_width

		local buttonsHolder = digForComponent(mercenary_display, "buttons_holder")
		if buttonsHolder then
			for i=0, buttonsHolder:ChildCount()-1 do
				local recruitButton = UIComponent(buttonsHolder:Find(i))
				if recruitButton then
					recruitButton:SetDockingPoint(5)
					recruitButton:SetCanResizeWidth(false)
				end
			end
		end

		local listClip = digForComponent(mercenary_display, "list_clip")
		if listClip then
			listClip:SetCanResizeWidth(true)
                       
            mercenary_display:SetCanResizeWidth(true)
			mercenary_display:Resize(mercenary_display_width, mercenary_display:Height())

			local list_box = digForComponent(listClip, "list_box")
			if list_box then
                list_box:SetCanResizeWidth(true)         
                
				for i=0, list_box:ChildCount()-1 do
					local recruitmentSource = UIComponent(list_box:Find(i))
					if recruitmentSource then
						recruitmentSource:SetCanResizeWidth(true)
						recruitmentSource:Resize(mercenary_display_width - 10, recruitmentSource:Height())
						recruitmentSource:SetCanResizeWidth(false)
						
						local tx_merc_count = digForComponent(recruitmentSource, "tx_merc_count")
						if tx_merc_count then
							tx_merc_count:SetDockingPoint(5)
						end
					end
				end
				
                --[[if screen_h > 1080 then
                    local new_list_clip_height = 210 * list_box:ChildCount()
                    --local new_list_clip_height = (listClip:Height() + 20)
                    listClip:SetCanResizeHeight(true)
                    listClip:Resize(listClip:Width(), new_list_clip_height)
                    listClip:SetCanResizeHeight(false)
                end--]]
			end
			
			mercenary_display:SetCanResizeWidth(false)
            list_box:SetCanResizeWidth(false)
			listClip:SetCanResizeWidth(false)
		end
    end

	local allied_recruitment_display = find_uicomponent(recruitment_options, "allied_recuitment_display")
	if allied_recruitment_display
	and allied_recruitment_display:Visible() then
		allied_recruitment_display:SetCanResizeWidth(true)

		local allied_faction_dropdown = digForComponent(allied_recruitment_display, "allied_factions_dropdown")
		allied_faction_dropdown:SetCanResizeWidth(false)

		local allied_outpost_button = digForComponent(allied_recruitment_display, "outpost_button")
		allied_outpost_button:SetCanResizeWidth(false)

		allied_recruitment_display:Resize(new_width, allied_recruitment_display:Height())
		allied_recruitment_display:SetCanResizeWidth(false)
		local recruitment_holder = digForComponent(allied_recruitment_display, "recruitment_holder")

		if recruitment_holder then
            recruitment_holder:SetCanResizeWidth(true)
            recruitment_holder:Resize(new_width, recruitment_holder:Height())

            local listview = digForComponent(allied_recruitment_display, "listview")
            if listview then
                listview:SetCanResizeWidth(true)
                listview:Resize(new_width - 60, listview:Height())
                
                local alliedUnitList = digForComponent(listview, "allied_unit_list")
                if alliedUnitList then
                    alliedUnitList:SetCanResizeWidth(true)
                    for i=0, alliedUnitList:ChildCount()-1 do
                        local comp = UIComponent(alliedUnitList:Find(i))
                        if comp then
                            comp:SetCanResizeWidth(true)
                            comp:Resize(81, comp:Height())
                            comp:SetCanResizeWidth(false)
                        end
                    end
                end
            end
            recruitment_holder:SetCanResizeWidth(false)
        end
		
		-- Align smoke transparency effect
		-- Different width from other recruitment sources
		local panel_smoke_t = find_uicomponent(title_docker, "panel_smoke_t")
		if panel_smoke_t then
			panel_smoke_t:SetCanResizeWidth(true)
			panel_smoke_t:Resize(title_docker_width + 12, panel_smoke_t:Height())
			panel_smoke_t:SetCanResizeWidth(false)
		end
    end

	recruitment_docker:SetCanResizeWidth(false)
	recruitment_options:SetCanResizeWidth(false)
	recruitment_listbox:SetCanResizeWidth(false)

	local title_docker = digForComponent(recruitment_docker, "title_docker")
	title_docker:SetCanResizeWidth(true)
	title_docker:Resize(new_width+59, title_docker:Height())
	title_docker:SetCanResizeWidth(false)
end

local function adjust_char_panel()
	local screen_w, screen_h = core:get_screen_resolution()
	if screen_h < 1000 then return end

	local ui_root = core:get_ui_root()
	local character_panel = find_uicomponent(ui_root, "character_panel")
	if not character_panel then return end

	local general_selection_panel = digForComponent(character_panel, "general_selection_panel")
	local character_list_parent = digForComponent(general_selection_panel, "character_list_parent")
	local character_list = digForComponent(character_list_parent, "character_list")

	character_panel:SetCanResizeHeight(true)
	character_panel:SetCanResizeWidth(true)
	character_panel:Resize(character_panel:Width(), 990)

	local character_panel_info_holder = find_uicomponent(character_panel, "character_panel_info_holder")
	if character_panel_info_holder then
		character_panel_info_holder:SetCanResizeHeight(true)
		character_panel_info_holder:SetCanResizeWidth(true)
		character_panel_info_holder:Resize(character_panel_info_holder:Width(), 956)
	end

	if general_selection_panel then
		general_selection_panel:SetCanResizeHeight(true)
		general_selection_panel:SetCanResizeWidth(true)
		general_selection_panel:Resize(general_selection_panel:Width(), 758)
	end

	character_list_parent:SetCanResizeHeight(true)
	character_list_parent:SetCanResizeWidth(true)
	character_list_parent:Resize(character_list_parent:Width(), 700)

	local listview = digForComponent(character_list, "listview")
	local list_clip = digForComponent(character_list, "list_clip")
	local list_box = digForComponent(character_list, "list_box")

	character_list:SetCanResizeHeight(true)
	character_list:SetCanResizeWidth(true)
	character_list:Resize(character_list:Width(), 700)

	listview:SetCanResizeHeight(true)
	listview:SetCanResizeWidth(true)
	listview:Resize(listview:Width(), 700)

	list_clip:SetCanResizeHeight(true)
	list_clip:SetCanResizeWidth(true)
	list_clip:Resize(list_clip:Width(), 700)

	local list_box = digForComponent(listview, "list_box")
	if list_box then
		list_box:SetCanResizeWidth(true)
		list_box:SetCanResizeHeight(true)
		for i=0, list_box:ChildCount()-1 do
			local comp = UIComponent(list_box:Find(i))
			if comp then
				comp:SetCanResizeWidth(true)
				comp:SetCanResizeHeight(true)
				comp:Resize(513, 139)
			end
		end
	end
end

local function adjust_diplomacy_panel()
	if mod.dont_resize_diplomacy then
		return
	end

	local screen_w, screen_h = core:get_screen_resolution()
	if screen_h < 1000 then return end

	local ui_root = core:get_ui_root()

	local faction_panel = digForComponent(ui_root, "faction_panel")
	if not faction_panel then return end

	local new_height = 1020 + (mod.diplomacy_ui_resizing_adjustment or 0)
	local minimized_height = 442
	local minimized_height_to_check = 484
	faction_panel:SetCanResizeWidth(true)
	faction_panel:SetCanResizeHeight(true)
	faction_panel:Resize(faction_panel:Width(), new_height)
	faction_panel:SetCanResizeWidth(false)

	local help_button = find_uicomponent(ui_root, "diplomacy_dropdown", "faction_panel", "info_holder", "button_info")
	if not help_button then return end

	help_button:SetVisible(false)

	local minimize = find_uicomponent(ui_root, "diplomacy_dropdown", "faction_panel", "info_holder", "pj_minimize_button")
	if not minimize then
		minimize = UIComponent(help_button:CopyComponent("pj_minimize_button"))
	end
	if not minimize then return end

	minimize:SetVisible(true)
	minimize:SetImagePath("ui/skins/default/icon_toggle_vertical_panel.png", 0)
	minimize:SetTooltipText("Minimize", true)
	minimize:SetImageRotation(0, math.rad(0))

	local resize_button = find_uicomponent(ui_root, "diplomacy_dropdown", "faction_panel", "faction_panel_top", "button_enlarge_br")
	if resize_button then
		resize_button:SetDockingPoint(3)
		resize_button:SetDockOffset(62,-12)
	end

	local campaign_filters = find_uicomponent(ui_root, "diplomacy_dropdown", "overlay_bar", "campaign_filters")
	if not campaign_filters then return end

	local fil = digForComponent(campaign_filters, "settlement_filter")
	local op = digForComponent(campaign_filters, "pj_diplomacy_opacity_button")
	if not op then
		op = UIComponent(fil:CopyComponent("pj_diplomacy_opacity_button"))
		op:SetImagePath("ui/skins/default/icon_province_details.png", 10)
	end
	op:SetTooltipText("Toggle Diplomacy Panel Transparency", true)

	core:remove_listener('pj_recruitment_ui_on_pj_diplomacy_opacity_button_clicked')
	core:add_listener(
		'pj_recruitment_ui_on_pj_diplomacy_opacity_button_clicked',
		'ComponentLClickUp',
		function(context)
			return context.string == "pj_diplomacy_opacity_button"
				or context.string == "pj_minimize_button"
		end,
		function(context)
			local component_id = context.string
			if component_id == "pj_diplomacy_opacity_button" then
				if faction_panel:Opacity() == 75 then
					faction_panel:PropagateOpacity(255)
				else
					faction_panel:PropagateOpacity(75)
				end
			elseif component_id == "pj_minimize_button" then
				if faction_panel:Height() < 600 then
					faction_panel:Resize(faction_panel:Width(), new_height)
					minimize:SetImageRotation(0, math.rad(0))
					minimize:SetTooltipText("Minimize", true)
				else
					faction_panel:Resize(faction_panel:Width(), minimized_height)
					minimize:SetImageRotation(0, math.rad(180))
					minimize:SetTooltipText("Maximize", true)
				end
			end
		end,
		true
	)
end

-- local function adjust_character_details_panel()
-- 	local screen_w, screen_h = core:get_screen_resolution()
-- 	if screen_h < 1000 then return end

-- 	core:remove_listener("pj_recruitment_ui_on_character_details_panel_real_repeat_cb")
-- 	core:add_listener(
-- 			"pj_recruitment_ui_on_character_details_panel_real_repeat_cb",
-- 			"RealTimeTrigger",
-- 			function(context)
-- 					return context.string == "pj_recruitment_ui_on_character_details_panel_real_timer"
-- 			end,
-- 			function()
-- 				local ui_root = core:get_ui_root()
-- 				local character_details_panel = digForComponent(ui_root, "character_details_panel", 1)
-- 				if not character_details_panel then
-- 					real_timer.unregister("pj_recruitment_ui_on_character_details_panel_real_timer")
-- 					core:remove_listener("pj_recruitment_ui_on_character_details_panel_real_repeat_cb")
-- 					return
-- 				end

-- 				local x,y = character_details_panel:Position()
-- 				local ancillary_selector = digForComponent(character_details_panel, "ancillary_selector")
-- 				if not ancillary_selector then return end
-- 				local listview = digForComponent(ancillary_selector, "listview")
-- 				if not listview then return end

-- 				ancillary_selector:SetCanResizeHeight(true)
-- 				listview:SetCanResizeHeight(true)
-- 				ancillary_selector:Resize(30,940+80)
-- 				listview:Resize(500,900+80)

-- 				local width_adjustment = 0
-- 				local cpd_w = character_details_panel:Width()
-- 				if cpd_w ~= 1920 then
-- 					width_adjustment = cpd_w - 1920
-- 				end
-- 				ancillary_selector:MoveTo(x+width_adjustment/2+740, y+55)
-- 				ancillary_selector:RegisterTopMost()
-- 			end,
-- 			true
-- 	)

-- 	real_timer.unregister("pj_recruitment_ui_on_character_details_panel_real_timer")
-- 	real_timer.register_repeating("pj_recruitment_ui_on_character_details_panel_real_timer", 0)
-- end

local function adjust_pre_and_post_battle_panel(combatants_panel)
	local target_delta = 130 -- vanilla is 620, new one is 750, 750-620
	local listview = digForComponent(combatants_panel, "listview")
	if not listview then return end

	local vslider = digForComponent(listview, "vslider")
	if not vslider then return end

	local army = find_uicomponent(combatants_panel, "army") -- vanilla height is 569
	if not army then return end

	local units_and_banners_parent = find_uicomponent(army, "units_and_banners_parent") -- vanilla height is 564
	if not units_and_banners_parent then return end

	local subPanelsHeight = 0

	for i = 0, units_and_banners_parent:ChildCount() - 1 do
		local uicchild = UIComponent(units_and_banners_parent:Find(i))
		if uicchild and uicchild:Visible() and uicchild:Id() ~= "units_window" then
			subPanelsHeight = subPanelsHeight + uicchild:Height()
		end
	end

	-- local ancillary_panel_height = 0
	-- local ancillary_banners = find_uicomponent(combatants_panel, "army", "units_and_banners_parent", "ancillary_banners")
	-- if ancillary_banners and ancillary_banners:Visible() then
	-- 	ancillary_panel_height = ancillary_banners:Height()
	-- end

	-- local ability_charge_panel_height = 0
	-- local ability_charge_panel = find_uicomponent(combatants_panel, "army", "units_and_banners_parent", "ability_charge_panel")
	-- if ability_charge_panel and ability_charge_panel:Visible() then
	-- 	ability_charge_panel_height = ability_charge_panel:Height()
	-- end

	if vslider:Visible() then
		units_and_banners_parent:SetCanResizeHeight(true)
		units_and_banners_parent:Resize(units_and_banners_parent:Width(), 564+target_delta)

		army:SetCanResizeHeight(true)
		army:Resize(army:Width(), 569+target_delta)

		combatants_panel:SetCanResizeWidth(true)
		combatants_panel:SetCanResizeHeight(true)
		combatants_panel:Resize(combatants_panel:Width(), 750) -- vanilla is 620
		listview:Resize(listview:Width(), 750-53-subPanelsHeight)

		cm:callback(function()
			local slaanesh_promise_holder = find_uicomponent(combatants_panel, "army", "units_and_banners_parent", "slaanesh_promise_holder")
			if slaanesh_promise_holder and slaanesh_promise_holder:Visible() then
				local lx,ly = listview:Position()
				local sx,sy = slaanesh_promise_holder:Position()
				slaanesh_promise_holder:MoveTo(sx, ly+listview:Height())
			end

			local dechala_corrupt_holder = find_uicomponent(combatants_panel, "army", "units_and_banners_parent", "dlc27_dechala_corrupt_holder")
			if dechala_corrupt_holder and dechala_corrupt_holder:Visible() then
				local lx,ly = listview:Position()
				local sx,sy = dechala_corrupt_holder:Position()
				dechala_corrupt_holder:MoveTo(sx, ly+listview:Height())
			end
		end,0)
	end
end

local faction_bundles_update = function()
end

core:remove_listener("pj_recruitment_ui_real_timer_adjust_faction_bundles_cb")
core:add_listener(
		"pj_recruitment_ui_real_timer_adjust_faction_bundles_cb",
		"RealTimeTrigger",
		function(context)
				return context.string == "pj_recruitment_ui_real_timer_adjust_faction_bundles"
		end,
		function()
			faction_bundles_update()
		end,
		true
)

local function resize_objectives_screen()
	local screen_w, screen_h = core:get_screen_resolution()
	if screen_h < 1000 then return end

	local ui_root = core:get_ui_root()

    local new_height = 900;

	local os = find_uicomponent(ui_root, "objectives_screen")
	if not os then return end
	os:SetCanResizeHeight(true)
	os:Resize(os:Width(), new_height)

	local TabGroup = find_uicomponent(os, "TabGroup")
	if not TabGroup then return end

    local subpanel_missions = find_uicomponent(os, "subpanel_missions")
    local mission_list_view = find_uicomponent(subpanel_missions, "mission_list_view")
    local mission_details_list = find_uicomponent(subpanel_missions, "mission_details_list")
	local mission_list_view_dock_x, mission_list_view_dock_y =  mission_list_view:GetDockOffset()

	if mission_list_view_dock_y == 34 then
		mission_list_view:SetDockOffset(mission_list_view_dock_x, mission_list_view_dock_y+15)
		local mission_details_list_dock_x, mission_details_list_dock_y =  mission_details_list:GetDockOffset()
		mission_details_list:SetDockOffset(mission_details_list_dock_x, mission_details_list_dock_y+15)
	end

    subpanel_missions:SetCanResizeHeight(true)
	subpanel_missions:Resize(subpanel_missions:Width(), new_height)
    mission_list_view:SetCanResizeHeight(true)
	mission_list_view:Resize(mission_list_view:Width(), new_height-100)
    mission_details_list:SetCanResizeHeight(true)
	mission_details_list:Resize(mission_details_list:Width(), new_height-125)

	local tab_details_child = find_uicomponent(mission_details_list, "tab_details_child")
	tab_details_child:SetCanResizeHeight(true)
	tab_details_child:Resize(tab_details_child:Width(), new_height-125)

		local subpanel_victory_conditions = find_uicomponent(os, "subpanel_victory_conditions")
    local tree_holder = find_uicomponent(subpanel_victory_conditions, "tree_holder")
    local list_holder = find_uicomponent(subpanel_victory_conditions, "list_holder")

    subpanel_victory_conditions:SetCanResizeHeight(true)
	subpanel_victory_conditions:Resize(subpanel_victory_conditions:Width(), new_height)
    tree_holder:SetCanResizeHeight(true)

	tree_holder:Resize(tree_holder:Width(), new_height-130)
    list_holder:SetCanResizeHeight(true)
	list_holder:Resize(list_holder:Width(), new_height-130)

	local parchment = find_uicomponent(os, "parchment")
	if parchment then
		parchment:SetCanResizeHeight(true)
		parchment:Resize(parchment:Width(), new_height-75)
	end

	local tab_victory_conditions = find_uicomponent(TabGroup, "tab_victory_conditions")
	if not tab_victory_conditions then return end

	local tab_child = find_uicomponent(tab_victory_conditions, "tab_child")
	if not tab_child then return end

	tab_child:SetCanResizeHeight(true)
	tab_child:Resize(tab_child:Width(), new_height-70)

	local victory_conditions_buttons_parent = find_ui_component_str("root > objectives_screen > TabGroup > tab_victory_conditions > tab_child > tree_holder > victory_type_tree > slot_parent")
	if not victory_conditions_buttons_parent then return end
	if victory_conditions_buttons_parent:ChildCount() < 1 then return end

	local first_victory_condition_button = UIComponent(victory_conditions_buttons_parent:Find(0))
	if not first_victory_condition_button then return end

	--- check if there is victory conditions overhaul button
	for i=0, victory_conditions_buttons_parent:ChildCount()-1 do
		local vic_condition_address = victory_conditions_buttons_parent:Find(i)
		local vic_condition_group = vic_condition_address and UIComponent(vic_condition_address)
		if vic_condition_group then
			if string.find(vic_condition_group:Id(), "vco_") == 1 then
				first_victory_condition_button = vic_condition_group
				break
			end
		end
	end

	first_victory_condition_button:SimulateLClick()
end

core:remove_listener("pj_recruitment_ui_on_objectives_screen_opened")
core:add_listener(
	"pj_recruitment_ui_on_objectives_screen_opened",
	"PanelOpenedCampaign",
	function(context)
		return context.string == "objectives_screen"
	end,
	function()
		cm:callback(function()
			resize_objectives_screen()
		end, 0.1)
	end,
	true
)

-- local function resize_character_details_panel()
-- 	if not mod.is_char_skills_resizing_enabled then return end

-- 	core:remove_listener("pj_recruitment_ui_on_character_details_panel_resize_real_repeat_cb")
-- 	core:add_listener(
-- 			"pj_recruitment_ui_on_character_details_panel_resize_real_repeat_cb",
-- 			"RealTimeTrigger",
-- 			function(context)
-- 					return context.string == "pj_recruitment_ui_on_character_details_panel_resize_real_timer"
-- 			end,
-- 			function()
-- 				local ui_root = core:get_ui_root()
-- 				local character_details_panel = find_uicomponent(ui_root, "character_details_panel")
-- 				if not character_details_panel then
-- 					real_timer.unregister("pj_recruitment_ui_on_character_details_panel_resize_real_timer")
-- 					core:remove_listener("pj_recruitment_ui_on_character_details_panel_resize_real_repeat_cb")
-- 					return
-- 				end

-- 				local screen_w = core:get_screen_resolution()
-- 				local new_width = screen_w + (mod.char_skills_resizing_adjustment or 0)

-- 				if character_details_panel:Width() ~= new_width then
-- 					character_details_panel:SetCanResizeWidth(true)
-- 					character_details_panel:Resize(new_width, character_details_panel:Height())
-- 				end
-- 			end,
-- 			true
-- 	)

-- 	real_timer.unregister("pj_recruitment_ui_on_character_details_panel_resize_real_timer")
-- 	real_timer.register_repeating("pj_recruitment_ui_on_character_details_panel_resize_real_timer", 0)
-- end

-- core:remove_listener("pj_recruitment_ui_on_character_details_panel_opened_resize")
-- core:add_listener(
-- 	"pj_recruitment_ui_on_character_details_panel_opened_resize",
-- 	"PanelOpenedCampaign",
-- 	function(context)
-- 		return context.string == "character_details_panel"
-- 	end,
-- 	function()
-- 		resize_character_details_panel()
-- 	end,
-- 	true
-- )

local already_adjusted_technology_subgroups = false

local function resize_technology_panel()
	if not mod.is_technology_panel_resizing_enabled then return end

	local ui_root = core:get_ui_root()
	local technology_panel = find_uicomponent(ui_root, "technology_panel")
	if not technology_panel then return end

	local old_w = technology_panel:Width()
	local pj_children = {}
	local building_group_parent = find_uicomponent(technology_panel, "building_group_parent")
	for i=0, building_group_parent:ChildCount()-1 do
		local child = UIComponent(building_group_parent:Find(i))
		local x = child:Position()
		pj_children[child:Id()] = {child:Width(), x}
	end

	local screen_w = core:get_screen_resolution()
	technology_panel:SetCanResizeWidth(true)
	technology_panel:Resize(screen_w + (mod.technology_panel_resizing_adjustment or 0), technology_panel:Height())

	if not already_adjusted_technology_subgroups then
		cm:callback(function()
			local ui_root = core:get_ui_root()
			local technology_panel = find_uicomponent(ui_root, "technology_panel")
			local diff = technology_panel:Width() - old_w
			local building_group_parent = find_uicomponent(technology_panel, "building_group_parent")
			for child_id, info in pairs(pj_children) do
				local child_address = building_group_parent:Find(child_id)
				local child = child_address and UIComponent(child_address)
				if child then
					child:SetCanResizeWidth(true)
					child:Resize(info[1], child:Height())
					local _, y = child:Position()
					child:MoveTo(info[2]-diff/2, y)
				end
			end

			already_adjusted_technology_subgroups = true
		end, 0)
	end
end

core:remove_listener("pj_recruitment_ui_on_technology_panel_opened_resize")
core:add_listener(
	"pj_recruitment_ui_on_technology_panel_opened_resize",
	"PanelOpenedCampaign",
	function(context)
		return context.string == "technology_panel"
	end,
	function()
		resize_technology_panel()
	end,
	true
)

core:remove_listener('pj_recruitment_ui_on_mission_click')
core:add_listener(
    'pj_recruitment_ui_on_mission_click',
    'ComponentLClickUp',
    function(context)
        return context.string:starts_with("CcoCampaignMission")
    end,
    function(context)
        resize_objectives_screen()
    end,
    true
)

core:remove_listener('pj_recruitment_ui_on_outpost_dropdown_click')
core:add_listener(
    'pj_recruitment_ui_on_outpost_dropdown_click',
    'ComponentLClickUp',
    function(context)
        return context.string:starts_with("option")
    end,
    function(context)
        resize_recruitment_panel()
    end,
    true
)

core:remove_listener('pj_recruitment_ui_on_stance_change_click')
core:add_listener(
    'pj_recruitment_ui_on_stance_change_click',
    'ComponentLClickUp',
    function(context)
        return context.string:starts_with("button_MILITARY_FORCE_ACTIVE_STANCE_TYPE_")
    end,
    function(context)
        cm:callback(function()
            resize_recruitment_panel()
        end, 0.1)
    end,
    true
)

local function first_tick_cb()
	core:remove_listener('pj_recruitment_ui_hide_other_faction_flags')
	core:add_listener(
		'pj_recruitment_ui_hide_other_faction_flags',
		'ComponentLClickUp',
		function(context)
			return context.string == "dy_flag"
		end,
		function(context)
			local parent = UIComponent(UIComponent(context.component):Parent())
			if parent:Id() ~= "other_faction_overlay" then return end

			parent:SetVisible(false)
		end,
		true
	)

	core:remove_listener("pj_recruitment_ui_on_panel_opened")
	core:add_listener(
		"pj_recruitment_ui_on_panel_opened",
		"PanelOpenedCampaign",
		function(context)
			return context.string == "units_recruitment" or context.string == "mercenary_recruitment"
		end,
		function()
			cm:callback(function()
				resize_recruitment_panel()
			end, 0.1)
		end,
		true
	)

	core:remove_listener("pj_recruitment_ui_on_character_panel_opened")
	core:add_listener(
		"pj_recruitment_ui_on_character_panel_opened",
		"PanelOpenedCampaign",
		function(context)
			return context.string == "character_panel"
		end,
		function()
			cm:callback(function()
				if cm:get_local_faction_name(true) == "wh2_main_hef_yvresse" then
					local groms_invasion_holder = find_uicomponent(core:get_ui_root(), "layout", "groms_invasion_holder")
					if groms_invasion_holder then
						groms_invasion_holder:SetVisible(false)
					end
				end

				adjust_char_panel()
			end, 0.1)
		end,
		true
	)

	core:remove_listener("pj_recruitment_ui_on_character_panel_closed")
	core:add_listener(
		"pj_recruitment_ui_on_character_panel_closed",
		"PanelClosedCampaign",
		function(context)
			return context.string == "character_panel"
		end,
		function()
			cm:callback(function()
				if cm:get_local_faction_name(true) == "wh2_main_hef_yvresse" then
					local groms_invasion_holder = find_uicomponent(core:get_ui_root(), "layout", "groms_invasion_holder")
					if groms_invasion_holder then
						groms_invasion_holder:SetVisible(true)
					end
				end
			end, 0.1)
		end,
		true
	)

	core:remove_listener('pj_recruitment_ui_on_character_panel_army_or_hero_recruit_clicked')
	core:add_listener(
		'pj_recruitment_ui_on_character_panel_army_or_hero_recruit_clicked',
		'ComponentLClickUp',
		function(context)
			return cm:get_campaign_ui_manager():is_panel_open("character_panel")
				and (context.string == "button_agents" or context.string == "button_create_army")
		end,
		function()
			cm:callback(
				function()
					adjust_char_panel()
				end,
				0.1
			)
		end,
		true
	)

	core:remove_listener("pj_recruitment_ui_on_diplomacy_panel_opened")
	core:add_listener(
		"pj_recruitment_ui_on_diplomacy_panel_opened",
		"PanelOpenedCampaign",
		function(context)
			return context.string == "diplomacy_dropdown"
		end,
		function()
			cm:callback(function()
				adjust_diplomacy_panel()
			end, 0.1)
		end,
		true
	)

	-- core:remove_listener("pj_recruitment_ui_on_character_details_panel_opened")
	-- core:add_listener(
	-- 	"pj_recruitment_ui_on_character_details_panel_opened",
	-- 	"PanelOpenedCampaign",
	-- 	function(context)
	-- 		return context.string == "character_details_panel"
	-- 	end,
	-- 	function()
	-- 		cm:callback(function()
	-- 			adjust_character_details_panel()
	-- 		end, 0.1)
	-- 	end,
	-- 	true
	-- )

	core:remove_listener("pj_recruitment_ui_on_popup_pre_battle_panel_opened")
	core:add_listener(
		"pj_recruitment_ui_on_popup_pre_battle_panel_opened",
		"PanelOpenedCampaign",
		function(context)
			return context.string == "popup_pre_battle"
		end,
		function()
			if cm:is_multiplayer() then return end

			cm:callback(function()
				local screen_w, screen_h = core:get_screen_resolution()
				if screen_h < 1000 then return end

				local ui_root = core:get_ui_root()
				local enemy_combatants_panel = find_uicomponent(ui_root, "popup_pre_battle", "enemy_combatants_panel")
				if not enemy_combatants_panel then return end
				adjust_pre_and_post_battle_panel(enemy_combatants_panel)

				local allies_combatants_panel = find_uicomponent(ui_root, "popup_pre_battle", "allies_combatants_panel")
				if not allies_combatants_panel then return end
				adjust_pre_and_post_battle_panel(allies_combatants_panel)
			end, 0.2)
		end,
		true
	)

	core:remove_listener("pj_recruitment_ui_on_popup_battle_results_panel_opened")
	core:add_listener(
		"pj_recruitment_ui_on_popup_battle_results_panel_opened",
		"PanelOpenedCampaign",
		function(context)
			return context.string == "popup_battle_results"
		end,
		function()
			if cm:is_multiplayer() then return end

			cm:callback(function()
				local screen_w, screen_h = core:get_screen_resolution()
				if screen_h < 1000 then return end

				local ui_root = core:get_ui_root()
				local enemy_combatants_panel = find_uicomponent(ui_root, "popup_battle_results", "enemy_combatants_panel")
				if not enemy_combatants_panel then return end
				adjust_pre_and_post_battle_panel(enemy_combatants_panel)

				local allies_combatants_panel = find_uicomponent(ui_root, "popup_battle_results", "allies_combatants_panel")
				if not allies_combatants_panel then return end
				adjust_pre_and_post_battle_panel(allies_combatants_panel)
			end, 0.2)
		end,
		true
	)

	real_timer.unregister("pj_recruitment_ui_real_timer_adjust_faction_bundles")
	real_timer.register_repeating("pj_recruitment_ui_real_timer_adjust_faction_bundles", 0)
end

cm:add_first_tick_callback(first_tick_cb)

if debug.traceback():find('pj_loadfile') then
	first_tick_cb()
end

mod.update_settings = function(mct)
	local my_mod = mct:get_mod_by_key("pj_recruitment_ui")

	mod.recruitment_ui_resizing_adjustment = my_mod:get_option_by_key("pj_recruitment_ui_recruitment_panel_resizing_adjustment"):get_finalized_setting()
	mod.dont_resize_diplomacy = my_mod:get_option_by_key("pj_recruitment_ui_dont_resize_diplomacy"):get_finalized_setting()
	mod.diplomacy_ui_resizing_adjustment = my_mod:get_option_by_key("pj_recruitment_ui_diplomacy_panel_resizing_adjustment"):get_finalized_setting()

	-- mod.is_char_skills_resizing_enabled = my_mod:get_option_by_key("pj_recruitment_ui_is_char_skills_resizing_enabled"):get_finalized_setting()
	-- mod.char_skills_resizing_adjustment = my_mod:get_option_by_key("pj_recruitment_ui_char_skills_resizing_adjustment"):get_finalized_setting()

	-- mod.is_technology_panel_resizing_enabled = my_mod:get_option_by_key("pj_recruitment_ui_is_technology_panel_resizing_enabled"):get_finalized_setting()
	-- mod.technology_panel_resizing_adjustment = my_mod:get_option_by_key("pj_recruitment_ui_technology_panel_resizing_adjustment"):get_finalized_setting()
	-- mod.are_solved_dials_enabled = my_mod:get_option_by_key("pj_recruitment_ui_solved_dials_enabled"):get_finalized_setting()
end

core:remove_listener("pj_recruitment_ui_mct_init_cb")
core:add_listener(
    "pj_recruitment_ui_mct_init_cb",
    "MctInitialized",
    true,
    function(context)
			local mct = context:mct()
			mod.update_settings(mct)
    end,
    true
)

core:remove_listener("pj_recruitment_ui_mct_finalized_cb")
core:add_listener(
	"pj_recruitment_ui_mct_finalized_cb",
	"MctFinalized",
	true,
	function(context)
		local mct = context:mct()
		mod.update_settings(mct)
	end,
	true
)
