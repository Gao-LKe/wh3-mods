local function rejig_everything()
    local root_h = core:get_ui_root():Height()
    if root_h < 1440 then return end

    local custom_battle = find_uicomponent(core:get_ui_root(), "custom_battle")
    custom_battle:SetCanResizeWidth(true)
    custom_battle:SetCanResizeHeight(true)
    custom_battle:Resize(1920,1080+300)
    custom_battle:MoveTo(320, 180-180)

    local recruitment_visibility_parent = find_uicomponent(core:get_ui_root(), "recruitment_visibility_parent")
    recruitment_visibility_parent:Resize(1620,884+300)

    local button_select_race = find_uicomponent(core:get_ui_root(), "button_select_race")
    local popup_menu = find_uicomponent(button_select_race, "popup_menu")
    local listview = find_uicomponent(popup_menu, "listview")

    listview:SetCanResizeWidth(true)
    listview:SetCanResizeHeight(true)
    listview:Resize(794,456+400)
end

local function create_frontend_listeners()
    core:remove_listener("pj_recruitment_ui_frontend_custom_battle_transitions")
    core:add_listener(
            "pj_recruitment_ui_frontend_custom_battle_transitions",
            "FrontendScreenTransition",
            function(context)
                return context.string == "custom_battle"
            end,
            function()
                real_timer.unregister("pj_recruitment_ui_frontend_custom_battle_transitions_real_timer")
                real_timer.register_singleshot("pj_recruitment_ui_frontend_custom_battle_transitions_real_timer", 0)
            end,
            true
        )

    core:remove_listener("pj_recruitment_ui_frontend_custom_battle_transitions_cb")
    core:add_listener(
        "pj_recruitment_ui_frontend_custom_battle_transitions_cb",
        "RealTimeTrigger",
        function(context)
                return context.string == "pj_recruitment_ui_frontend_custom_battle_transitions_real_timer"
        end,
        function()
            rejig_everything()
        end,
        true
    )
end

core:add_ui_created_callback(
	function()
		create_frontend_listeners()
	end
)