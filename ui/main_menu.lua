-- Forward declarations for helper functions
local build_mod_buttons
local build_mod_button
local attach_account_button

-----------------------------
-- UI FUNCTIONS
-----------------------------

local create_UIBox_account_button = function()
	local status_colour = G.C.RED
	if MPAPI.connection_state.state == MPAPI.ConnectionState.CONNECTED then
		status_colour = G.C.WHITE
	elseif MPAPI.connection_state.state == MPAPI.ConnectionState.AUTHENTICATING or MPAPI.connection_state.state == MPAPI.ConnectionState.CONNECTING then
		status_colour = G.C.GOLD
	end

	local outer_width = 2.3
	local inner_width = 2.2

	local title_node = { n = G.UIT.R, config = { align = 'cm' }, nodes = {
		{ n = G.UIT.T, config = { text = localize('k_multiplayer'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
	} }

	local is_busy = MPAPI.connection_state.state == MPAPI.ConnectionState.CONNECTING or MPAPI.connection_state.state == MPAPI.ConnectionState.AUTHENTICATING
	local account_button_config = {
		align = 'cm', padding = 0.1, minw = inner_width, minh = 0.8, maxw = inner_width, r = 0.1,
		colour = is_busy and G.C.UI.BACKGROUND_INACTIVE or mix_colours(G.C.WHITE, G.C.GREY, 0.2),
	}
	if not is_busy then
		account_button_config.hover = true
		account_button_config.button = 'mpapi_account_button'
		account_button_config.shadow = true
	end

	local state = MPAPI.connection_state.state
	local account_button_label
	if state == MPAPI.ConnectionState.TOS_REQUIRED and not MPAPI.connection_state.tos_is_update then
		account_button_label = { n = G.UIT.T, config = {
			text = localize('b_sign_up'),
			scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true,
		} }
	elseif state == MPAPI.ConnectionState.TOS_REQUIRED then
		account_button_label = { n = G.UIT.T, config = {
			text = localize('b_sign_in'),
			scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true,
		} }
	else
		-- A long name goes on two lines instead of shrinking to an unreadable size.
		local rows = {}
		for _, line in ipairs(MPAPI.name_lines(MPAPI.connection_state.display_name)) do
			rows[#rows + 1] = { n = G.UIT.R, config = { align = 'cm' }, nodes = {
				{ n = G.UIT.T, config = { text = line, scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
			} }
		end
		account_button_label = { n = G.UIT.C, config = { align = 'cm' }, nodes = rows }
	end

	local account_button_node = {
		n = G.UIT.R,
		config = { align = 'cm' },
		nodes = {
			{
				n = G.UIT.C,
				config = account_button_config,
				nodes = { account_button_label },
			},
		},
	}

	local back_button_node = {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.03 },
		nodes = {
			{
				n = G.UIT.C,
				config = {
					align = 'cm',
					padding = 0.08,
					minw = inner_width,
					maxw = inner_width,
					minh = 0.6,
					r = 0.1,
					hover = true,
					shadow = true,
					colour = G.C.ORANGE,
					button = 'mpapi_back_button',
				},
				nodes = {
					{ n = G.UIT.R, config = { align = 'cm' }, nodes = {
						{ n = G.UIT.T, config = { text = localize('b_back'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
					} },
				},
			},
		},
	}

	-- Reserve the full inner width so the status text stays centred and the panel
	-- does not reflow as the text changes (e.g. a live matchmaking timer).
	local connection_state = { n = G.UIT.R, config = { align = 'cm', minw = inner_width }, nodes = {
		{ n = G.UIT.T, config = { ref_table = MPAPI.connection_state, ref_value = 'status_text', scale = 0.3, colour = status_colour, shadow = true } },
	} }

	-- Why the client is offline, under "Offline" (domain/offline_reason.lua).
	-- The panel is rebuilt on every state change, so the lines come and go
	-- with it.
	local offline_reason_nodes = {}
	local offline_reason = MPAPI.connection_state.offline_reason
	if offline_reason and MPAPI.connection_state.state == MPAPI.ConnectionState.DISCONNECTED then
		local server_message = MPAPI.connection_state.offline_server_message
		for _, line in ipairs(MPAPI.offline_reason_lines(offline_reason, server_message)) do
			local text = { n = G.UIT.T, config = { text = line, scale = 0.25, colour = status_colour, shadow = true } }
			offline_reason_nodes[#offline_reason_nodes + 1] = {
				n = G.UIT.R,
				config = { align = 'cm', minw = inner_width },
				nodes = { text },
			}
		end
	end

	-- The account's standing under the connection status (see
	-- api/connection/standing.lua): gold VERIFIED once the launcher has
	-- completed the Ranked integrity handshake (MPAPI.is_launcher_verified in
	-- api/connection/lifecycle.lua), nothing otherwise. Plain text, not a
	-- badge/pill.
	local standing_node = nil
	local standing_label = MPAPI._internal.standing_badge()
	if standing_label then
		standing_node = { n = G.UIT.R, config = { align = 'cm', minw = inner_width }, nodes = {
			{ n = G.UIT.T, config = { text = localize(standing_label.key), scale = 0.3, colour = standing_label.colour, shadow = true } },
		} }
	end

	local account_button_nodes = {
		title_node,
	}
	account_button_nodes[#account_button_nodes + 1] = account_button_node

	if MPAPI.get_focused_mod() then
		-- A mod's menu is shown: offer a back button to return to the game menu.
		account_button_nodes[#account_button_nodes + 1] = back_button_node
	else
		-- On the game main menu: list all registered mods.
		-- If the player is busy in a mod (in its lobby OR in its matchmaking queue),
		-- every other mod is greyed out; only the busy mod stays clickable (to re-enter).
		local mods = MPAPI.get_registered_mods()
		local engaged = MPAPI.get_busy_mod()
		for _, mod in ipairs(mods) do
			account_button_nodes[#account_button_nodes + 1] = build_mod_button(mod, inner_width, engaged)
		end
	end

	account_button_nodes[#account_button_nodes + 1] = connection_state
	for _, node in ipairs(offline_reason_nodes) do
		account_button_nodes[#account_button_nodes + 1] = node
	end
	if standing_node then
		account_button_nodes[#account_button_nodes + 1] = standing_node
	end

	return {
		n = G.UIT.ROOT,
		config = { align = 'cm', minw = outer_width, maxw = outer_width, colour = G.C.CLEAR },
		nodes = {
			{
				n = G.UIT.R,
				config = { align = 'cm', padding = 0.1, r = 0.1, emboss = 0.1, colour = MPAPI.C.MP_EDITION, minw = outer_width, maxw = outer_width },
				nodes = account_button_nodes,
			},
		},
	}
end

-- engaged_mod_id: the id of the mod the player is currently busy in (active lobby OR
-- matchmaking queue), or nil. When set, every other mod button is disabled so the player
-- cannot switch mods while committed. Clicking the busy mod re-enters it.
build_mod_button = function(mod, inner_width, engaged_mod_id)
	local is_installed = mod.main_menu_ui ~= nil
	local is_engaged = engaged_mod_id ~= nil and mod.id == engaged_mod_id
	local is_blocked = engaged_mod_id ~= nil and not is_engaged
	local is_disconnected = MPAPI.connection_state.state ~= MPAPI.ConnectionState.CONNECTED
	local is_disabled = not is_installed or is_blocked or is_disconnected

	local button_ref = { mod_id = mod.id }

	local button_nodes = {
		{ n = G.UIT.T, config = { text = mod.name, scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
	}
	local rows = {}
	for _, node in ipairs(button_nodes) do
		rows[#rows + 1] = { n = G.UIT.R, config = { align = 'cm' }, nodes = { node } }
	end

	local colour = (is_disabled and G.C.UI.BACKGROUND_INACTIVE) or (is_engaged and mix_colours(mod.colour or G.C.PURPLE, G.C.WHITE, 0.3)) or mod.colour or G.C.PURPLE

	local config = {
		align = 'cm',
		padding = 0.08,
		minw = inner_width,
		maxw = inner_width,
		minh = 0.6,
		r = 0.1,
		shadow = true,
		colour = colour,
	}

	if not is_disabled then
		config.hover = true
		config.button = 'mpapi_mod_button'
		config.ref_table = button_ref
		config.ref_value = 'mod_id'
	end

	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.03 },
		nodes = {
			{ n = G.UIT.C, config = config, nodes = rows },
		},
	}
end

attach_account_button = function()
	MPAPI.sendDebugMessage('[main_menu] attach_account_button queued | UIBOX: ' .. tostring(G.I and G.I.UIBOX and #G.I.UIBOX or '?'))
	G.E_MANAGER:add_event(Event({
		blockable = false,
		blocking = false,
		func = function()
			MPAPI.sendDebugMessage('[main_menu] as_uibox firing | UIBOX before: ' .. tostring(G.I and G.I.UIBOX and #G.I.UIBOX or '?'))
			MPAPI.account_button:as_uibox({ align = 'tli', offset = { x = -10, y = 0 }, major = G.ROOM_ATTACH, bond = 'Weak' }, function(uibox)
				uibox.alignment.offset.x = 0
				uibox:align_to_major()
			end)
			MPAPI.sendDebugMessage('[main_menu] as_uibox done | UIBOX after: ' .. tostring(G.I and G.I.UIBOX and #G.I.UIBOX or '?'))
			return true
		end,
	}))
end

-----------------------------
-- LOGIC FUNCTIONS
-----------------------------

-- The badge for the account's standing: {key, colour} for a verified
-- account, else nil (also before the server has said; the standing is
-- forgotten offline).
MPAPI._internal.standing_badge = function()
	local view = MPAPI.account_standing and MPAPI.account_standing()
	if MPAPI.standing.is_verified(view, MPAPI.is_launcher_verified()) then
		return { key = 'k_verified_cap', colour = G.C.GOLD }
	end
	return nil
end

G.FUNCS.mpapi_account_button = function(e)
	local state = MPAPI.connection_state.state
	if state == MPAPI.ConnectionState.CONNECTED then
		MPAPI.open_account_overlay()
	elseif state == MPAPI.ConnectionState.DISCONNECTED then
		MPAPI.sendDebugMessage('[main_menu] retry pressed | UIBOX: ' .. tostring(G.I and G.I.UIBOX and #G.I.UIBOX or '?') .. ' | ROOM_ATTACH scale: ' .. tostring(G.ROOM_ATTACH and G.ROOM_ATTACH.VT and G.ROOM_ATTACH.VT.scale or '?'))
		MPAPI.disconnect()
		MPAPI.connect(MPAPI.get_last_opts() or {})
	elseif state == MPAPI.ConnectionState.TOS_REQUIRED then
		if MPAPI._internal.show_tos_overlay then
			MPAPI._internal.show_tos_overlay(MPAPI.connection_state.tos_is_update, MPAPI.connection_state.tos_age_only)
		end
	end
end

G.FUNCS.mpapi_mod_button = function(e)
	local mod_id = e.config and e.config.ref_table and e.config.ref_table.mod_id
	if mod_id then
		MPAPI._internal.activate_mod(mod_id)
	end
end

G.FUNCS.mpapi_back_button = function(e)
	MPAPI._internal.deactivate_mod()
end

-----------------------------
-- GLOBAL UI ELEMENTS
-----------------------------

MPAPI.account_button = MPAPI.ui_element(create_UIBox_account_button)

-- The panel belongs to the main menu. Redrawn during a run it sits on top of the game, and
-- returning to the menu builds it again anyway.
local update_account_button = MPAPI.account_button.update
function MPAPI.account_button:update()
	if G.STAGE == G.STAGES.RUN then
		return
	end
	return update_account_button(self)
end

-----------------------------
-- OVERRIDES
-----------------------------

local _set_main_menu_UI_call_count = 0
local _set_main_menu_UI_ref = set_main_menu_UI
set_main_menu_UI = function()
	_set_main_menu_UI_call_count = _set_main_menu_UI_call_count + 1
	MPAPI.sendDebugMessage('[main_menu] set_main_menu_UI #' .. _set_main_menu_UI_call_count .. ' | UIBOX: ' .. tostring(G.I and G.I.UIBOX and #G.I.UIBOX or '?'))
	if not MPAPI._internal.rebuild_current_menu() then
		_set_main_menu_UI_ref()
	end

	attach_account_button()
end
