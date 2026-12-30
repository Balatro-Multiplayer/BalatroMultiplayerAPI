-- Forward declarations for helper functions
local multiplayer_account_title
local joker_preview
local account_info_row
local account_info_rows
local display_name_option_cycle
local discord_linking_buttons
local settings_row
local chat_section
local respectful_use_block
local build_account_tab_content
local build_chat_tab_content
local format_run_date
local match_status_label_and_colour
local rating_change_label_and_colour
local match_history_row
local build_history_tab_content
local fetch_history_page

-- Rows per Match History page: what fits the overlay (a server page is 20).
local HISTORY_ROWS_PER_PAGE = 10

-- Match History contrast: G.C.UI.TEXT_INACTIVE is grey at 60%
-- alpha (#88888899) and all but vanishes on the dark row panel, so headers and
-- quiet statuses use an opaque light grey (~#dedede, about 5:1 on G.C.L_BLACK).
local QUIET_TEXT = { 0.87, 0.87, 0.87, 1 }

local build_account_overlay_inner
local account_overlay_inner

-----------------------------
-- STATE
-----------------------------

-- tab: which of the three tabs is currently shown. history: the Match
-- History tab's own paginated fetch state, reset whenever the overlay is
-- freshly opened (MPAPI.open_account_overlay below) but preserved across
-- in-place :update() refreshes triggered by unrelated events (chat-enable
-- completion, connection-state changes -- see those call sites' own comments
-- further down).
local _state = {
	tab = 'account', -- 'account' | 'chat' | 'history'
	history = {
		-- page: the shown page (HISTORY_ROWS_PER_PAGE rows of runs).
		-- runs: every run fetched so far, newest first. runs_mine pages by
		-- cursor and returns more rows than fit the overlay, so the pages
		-- shown are slices of it; next_cursor is where the next server page
		-- starts (nil when there is none).
		page = 1,
		next_cursor = nil,
		loading = false,
		error = nil,
		runs = {},
	},
}

-- True when there are runs past the shown page, fetched or still on the server.
local function history_has_next_page()
	local h = _state.history
	return #h.runs > h.page * HISTORY_ROWS_PER_PAGE or h.next_cursor ~= nil
end

local TABS = {
	{ key = 'account', label_key = 'k_account_tab_account' },
	{ key = 'chat', label_key = 'k_account_tab_chat' },
	{ key = 'history', label_key = 'k_account_tab_history' },
}

-----------------------------
-- UI FUNCTIONS
-----------------------------

local create_UIBox_account_overlay = function()
	if MPAPI.connection_state.state ~= MPAPI.ConnectionState.CONNECTED then
		return G.FUNCS.exit_overlay_menu()
	end

	local contents = {
		{
			n = G.UIT.C,
			config = { align = 'cm', minw = 3, padding = 0.2, r = 0.1, colour = G.C.CLEAR },
			nodes = { account_overlay_inner.node },
		},
	}

	return create_UIBox_generic_options({ snap_back = true, contents = contents })
end

-- Title, tab strip, and whichever tab's content is currently selected --
-- separated from create_UIBox_account_overlay (same split as
-- ui/the_order.lua's the_order_inner vs create_UIBox_the_order) so a tab
-- switch or a history-page fetch only needs to swap this inner element's
-- children in place, not rebuild/reopen the whole overlay.
build_account_overlay_inner = function()
	-- The Chat tab is hidden entirely (not just shown-but-disabled) for an
	-- account that's permanently age-blocked from chat -- there's nothing
	-- for that tab to ever offer them, per MPAPI.connection_state.chat_blocked
	-- (set once during age verification, never changes -- see chat_section's
	-- own comments below).
	local active_tab = _state.tab
	if active_tab == 'chat' and MPAPI.connection_state.chat_blocked then
		active_tab = 'account'
	end

	local tab_cols = {}
	for _, tab in ipairs(TABS) do
		if tab.key ~= 'chat' or not MPAPI.connection_state.chat_blocked then
			local is_selected = (tab.key == active_tab)
			tab_cols[#tab_cols + 1] = {
				n = G.UIT.C,
				config = { align = 'cm', padding = 0.05 },
				nodes = {
					UIBox_button({
						label = { localize(tab.label_key) },
						button = is_selected and 'nil' or 'mpapi_account_select_tab',
						ref_table = { tab = tab.key },
						minw = 3,
						minh = 0.6,
						scale = 0.35,
						chosen = is_selected,
						colour = is_selected and G.C.RED or G.C.UI.BACKGROUND_INACTIVE,
						focus_args = { type = 'none' },
					}),
				},
			}
		end
	end
	local tab_strip = { n = G.UIT.R, config = { align = 'cm', padding = 0.08 }, nodes = tab_cols }

	local content_nodes
	if active_tab == 'chat' then
		content_nodes = build_chat_tab_content()
	elseif active_tab == 'history' then
		content_nodes = build_history_tab_content()
	else
		content_nodes = build_account_tab_content()
	end

	local nodes = { multiplayer_account_title(), tab_strip }
	for _, node in ipairs(content_nodes) do
		nodes[#nodes + 1] = node
	end

	return { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR }, nodes = nodes }
end

multiplayer_account_title = function()
	return { n = G.UIT.R, config = { align = 'cm', padding = 0.1 }, nodes = {
		{ n = G.UIT.T, config = { text = localize('k_multiplayer_account'), scale = 0.5, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
	} }
end

-- This function is heavily inspired by Galdur's Galdur.display_deck_preview()
-- Check out Galdur at https://github.com/Eremel/Galdur (version 1.2.1d)
joker_preview = function()
	local card = MPAPI.create_account_avatar({ mpapi_avatar_preview = true })

	return {
		n = G.UIT.C,
		config = { align = 'tm', padding = 0.15 },
		nodes = {
			{
				n = G.UIT.R,
				config = { minh = 5.95, minw = 3, maxw = 3, colour = G.C.BLACK, r = 0.1, align = 'bm', padding = 0.15, emboss = 0.05 },
				nodes = {
					{
						n = G.UIT.R,
						config = { align = 'cm', minh = 0.6, maxw = 2.8 },
						nodes = {
							{
								n = G.UIT.O,
								config = {
									id = 'your_avatar_1',
									object = DynaText({
										string = { localize('k_your_avatar_cap_1') },
										scale = 0.75,
										colours = { G.C.GREY },
										pop_in_rate = 5,
										silent = true,
									}),
								},
							},
						},
					},
					{
						n = G.UIT.R,
						config = { align = 'cm', minh = 0.6, maxw = 2.8 },
						nodes = {
							{
								n = G.UIT.O,
								config = {
									id = 'your_avatar_2',
									object = DynaText({
										string = { localize('k_your_avatar_cap_2') },
										scale = 0.75,
										colours = { G.C.GREY },
										pop_in_rate = 5,
										silent = true,
									}),
								},
							},
						},
					},
					{ n = G.UIT.R, config = { align = 'cm', minh = 0.2 } },
					{ n = G.UIT.R, config = { align = 'tm' }, nodes = { { n = G.UIT.O, config = { object = card } } } },
					{ n = G.UIT.R, config = { minh = 0.8, align = 'bm' }, nodes = {
						{ n = G.UIT.T, config = { text = localize('k_click_to_change'), scale = 0.6, colour = G.C.GREY } },
					} },
				},
			},
		},
	}
end

account_info_row = function(label, value_nodes)
	local label_w, value_w = 3.5, 4.5
	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.05, r = 0.1, colour = G.C.L_BLACK, emboss = 0.05 },
		nodes = {
			{ n = G.UIT.C, config = { align = 'cm', padding = 0.05, minw = label_w, maxw = label_w }, nodes = {
				{ n = G.UIT.T, config = { text = label, scale = 0.45, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
			} },
			{
				n = G.UIT.C,
				config = { align = 'cl', minh = 0.7, r = 0.1, minw = value_w, colour = G.C.BLACK, emboss = 0.05 },
				nodes = {
					{ n = G.UIT.C, config = { align = 'cm', padding = 0.05, r = 0.1, minw = value_w, maxw = value_w }, nodes = value_nodes },
				},
			},
		},
	}
end

account_info_rows = function(steam_name, name_colour, discord_linked)
	local name_row = function(label, value, colour)
		return account_info_row(label, {
			{ n = G.UIT.O, config = { object = DynaText({ string = { value }, colours = { colour }, shadow = true, float = true, scale = 0.45, maxw = 4.3 }) } },
		})
	end
	local rows = {
		account_info_row(localize('k_id'), {
			{ n = G.UIT.T, config = { text = MPAPI.connection_state.player_id, scale = 0.3, colour = G.C.UI.TEXT_INACTIVE } },
		}),
	}
	if MPAPI.connection_state.username_banned then
		-- While the username ban lasts, one row with the name everyone sees
		-- replaces the Steam and Discord names.
		rows[#rows + 1] = name_row(localize('k_account_username'), MPAPI.connection_state.display_name or steam_name, name_colour)
	else
		rows[#rows + 1] = name_row(localize('k_steam_username'), steam_name, name_colour)
		rows[#rows + 1] = name_row(
			localize('k_discord_username'),
			discord_linked and MPAPI.connection_state.discord_name or localize('k_not_linked'),
			discord_linked and G.C.GREEN or G.C.UI.TEXT_INACTIVE
		)
	end

	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.1 },
		nodes = rows,
	}
end

display_name_option_cycle = function(discord_linked)
	return {
		n = G.UIT.C,
		config = { align = 'cm', padding = 0.1 },
		nodes = {
			MPAPI.disableable_option_cycle({
				label = localize('k_display_name'),
				options = { localize('k_steam'), localize('k_discord') },
				current_option = MPAPI.connection_state.use_discord_name and 2 or 1,
				opt_callback = 'mpapi_change_use_discord_name',
				scale = 0.8,
				colour = MPAPI.C.MP_EDITION,
				focus_args = { nav = 'wide' },
				enabled = discord_linked,
			}).node,
		},
	}
end

discord_linking_buttons = function(discord_linked)
	local button = UIBox_button({ label = { localize('k_link_discord') }, button = 'mpapi_link_discord', minh = 0.7, scale = 0.4, colour = G.C.BLUE, focus_args = { nav = 'wide' } })

	if discord_linked then
		button = UIBox_button({ label = { localize('k_unlink_discord') }, button = 'mpapi_unlink_discord', minh = 0.7, scale = 0.4, colour = G.C.RED, focus_args = { nav = 'wide' } })
	end

	return {
		n = G.UIT.C,
		config = { align = 'cm', padding = 0.1 },
		nodes = {
			button,
		},
	}
end

settings_row = function(discord_linked)
	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.1 },
		nodes = {
			display_name_option_cycle(discord_linked),
			discord_linking_buttons(discord_linked),
		},
	}
end

-- Account tab: everything the overlay used to show unconditionally, minus
-- the chat section (moved to its own tab, see build_chat_tab_content below).
build_account_tab_content = function()
	local steam_name = MPAPI.connection_state.steam_name ~= '' and MPAPI.connection_state.steam_name or localize('k_unknown')
	local name_colour = G.C.GREEN
	if MPAPI.connection_state.is_temp then
		steam_name = steam_name .. ' ' .. localize('k_dev_mode_suffix')
		name_colour = G.C.GOLD
	end

	local discord_linked = MPAPI.connection_state.discord_name ~= ''

	return {
		{
			n = G.UIT.R,
			config = { align = 'cm', padding = 0.1 },
			nodes = {
				joker_preview(),
				{
					n = G.UIT.C,
					config = { align = 'cm', padding = 0.05 },
					nodes = {
						account_info_rows(steam_name, name_colour, discord_linked),
						settings_row(discord_linked),
					},
				},
			},
		},
	}
end

chat_section = function()
	local server_enabled = MPAPI.connection_state.chat_enabled
	local chat_blocked = MPAPI.connection_state.chat_blocked

	local nodes = {
		{
			n = G.UIT.R,
			config = { align = 'cm', padding = 0.06 },
			nodes = {
				{ n = G.UIT.T, config = {
					text = localize('k_chat_section_title'),
					scale = 0.38, colour = G.C.UI.TEXT_LIGHT, shadow = true,
				} },
			},
		},
	}

	if server_enabled and not chat_blocked then
		-- Client-side only — chat eligibility is set at account creation and
		-- never changes. A centered button whose own label carries the current
		-- state reads clearer here than a right-aligned toggle switch would.
		nodes[#nodes + 1] = {
			n = G.UIT.R,
			config = { align = 'cm', padding = 0.04 },
			nodes = {
				UIBox_button({
					label = { MPAPI.config.chat_enabled and localize('b_chat_on') or localize('b_chat_off') },
					button = 'mpapi_chat_toggle',
					minw = 3, minh = 0.7, scale = 0.4,
					colour = MPAPI.config.chat_enabled and G.C.GREEN or G.C.RED,
					focus_args = { nav = 'wide' },
				}),
			},
		}
		if MPAPI.config.chat_enabled then
			nodes[#nodes + 1] = {
				n = G.UIT.R,
				config = { align = 'cm', padding = 0.04 },
				nodes = {
					UIBox_button({
						id = MPAPI.chat.REBIND_BUTTON_ID,
						label = { MPAPI.chat.rebinding and localize('b_chat_key_waiting')
							or localize('b_chat_key'):format(MPAPI.chat.get_key():upper()) },
						button = 'mpapi_chat_rebind',
						minw = 3, minh = 0.6, scale = 0.35,
						colour = MPAPI.chat.rebinding and G.C.ORANGE or G.C.BLUE,
						focus_args = { nav = 'wide' },
					}),
				},
			}
		end
	elseif chat_blocked then
		nodes[#nodes + 1] = {
			n = G.UIT.R,
			config = { align = 'cm', padding = 0.04 },
			nodes = {
				{ n = G.UIT.T, config = {
					text = localize('k_chat_status_blocked'),
					scale = 0.35, colour = G.C.RED,
				} },
			},
		}
	else
		-- Not blocked, just never enabled (e.g. a legacy account predating the age-gate rollout)
		nodes[#nodes + 1] = {
			n = G.UIT.R,
			config = { align = 'cm', padding = 0.04 },
			nodes = {
				UIBox_button({
					label = { localize('k_chat_enable_title') },
					button = 'mpapi_open_chat_enable',
					minh = 0.7, scale = 0.4, colour = G.C.GREEN,
					focus_args = { nav = 'wide' },
				}),
			},
		}
	end

	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.1 },
		nodes = {
			{
				n = G.UIT.C,
				config = { align = 'cm', padding = 0.05, r = 0.1, colour = G.C.L_BLACK, emboss = 0.05 },
				nodes = nodes,
			},
		},
	}
end

respectful_use_block = function()
	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.1 },
		nodes = {
			{
				n = G.UIT.C,
				config = { align = 'cm', padding = 0.05, r = 0.1, colour = G.C.L_BLACK, emboss = 0.05 },
				nodes = {
					{ n = G.UIT.R, config = { align = 'cm', padding = 0.06 }, nodes = {
						{ n = G.UIT.T, config = { text = localize('k_chat_respectful_use_title'), scale = 0.38, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
					} },
					{ n = G.UIT.R, config = { align = 'cm', padding = 0.03 }, nodes = {
						{ n = G.UIT.T, config = { text = localize('k_chat_respectful_use_1'), scale = 0.3, colour = G.C.UI.TEXT_LIGHT } },
					} },
					{ n = G.UIT.R, config = { align = 'cm', padding = 0.03 }, nodes = {
						{ n = G.UIT.T, config = { text = localize('k_chat_respectful_use_2'), scale = 0.3, colour = G.C.UI.TEXT_LIGHT } },
					} },
					{ n = G.UIT.R, config = { align = 'cm', padding = 0.03 }, nodes = {
						{ n = G.UIT.T, config = { text = localize('k_chat_respectful_use_3'), scale = 0.3, colour = G.C.UI.TEXT_LIGHT } },
					} },
				},
			},
		},
	}
end

build_chat_tab_content = function()
	return { chat_section(), respectful_use_block() }
end

-- 'YYYY-MM-DD' out of a run's startedAt timestamp string, same extraction
-- BalatroMultiplayerPvP's ui/replay/replay_browser.lua already uses for its
-- own (unpaginated) replay list, kept split into its own column here rather
-- than concatenated into one label so status can be coloured independently.
format_run_date = function(run)
	return tostring(run.startedAt or ''):match('^(%d%d%d%d%-%d%d%-%d%d)') or '?'
end

-- The server's run statuses (Nakama runs_mine): agreed and partial both mean
-- the match finished with a result. completed/terminated are the old server's.
match_status_label_and_colour = function(status)
	if status == 'agreed' or status == 'partial' or status == 'completed' then
		return localize('k_match_status_completed'), G.C.GREEN
	end
	if status == 'disputed' then return localize('k_match_status_disputed'), G.C.ORANGE end
	if status == 'restarted' then return localize('k_match_status_restarted'), QUIET_TEXT end
	if status == 'active' then return localize('k_match_status_active'), G.C.GOLD end
	if status == 'abandoned' then return localize('k_match_status_abandoned'), QUIET_TEXT end
	if status == 'cancelled' then return localize('k_match_status_cancelled'), QUIET_TEXT end
	if status == 'terminated' then return localize('k_match_status_terminated'), QUIET_TEXT end
	return tostring(status), QUIET_TEXT
end

-- A rated run's rating change and the rating it left ('+12 (1512)'), green,
-- red or grey ('+0'), formatted like ui/ranked_result_notice.lua. Placement
-- games have no change to show (the notice shows the new rating instead).
-- nil when unrated.
rating_change_label_and_colour = function(run)
	local rating = run.rating
	local delta = rating and not rating.isPlacement and not rating.justPlaced and tonumber(rating.delta)
	if not delta then
		return nil
	end
	local label = string.format('%+d', delta)
	if tonumber(rating.newRating) then
		label = label .. string.format(' (%d)', rating.newRating)
	end
	local colour = delta > 0 and G.C.GREEN or delta < 0 and G.C.RED or QUIET_TEXT
	return label, colour
end

-- One row per run: date / lobby code / status, plus "View Log" (opens the
-- website's visual RLOG viewer -- apps/web's /matches/:runId page, same
-- automatic-decode-and-render viewer the site's own "My Matches" list links
-- to) and "View Replay" (dispatches to whichever mod registered a launcher
-- for this run's modId, see api/playback/registry.lua's register_launcher/
-- launch -- MPAPI itself doesn't know how to bootstrap a replay for any
-- given mod's gamemode). Per-run dynamic G.FUNCS names, same idiom
-- BalatroMultiplayerPvP's replay_browser.lua already uses for its own list.
match_history_row = function(run)
	local status_label, status_colour = match_status_label_and_colour(run.status)
	local rating_label, rating_colour = rating_change_label_and_colour(run)
	local can_replay = run.status ~= 'active'

	G.FUNCS['mpapi_match_history_view_log_' .. run.id] = function()
		-- Opens the match page logged in (a one-time login link), so a Device
		-- login player lands on it signed in too.
		MPAPI.open_web_page('/matches/' .. tostring(run.id))
	end

	G.FUNCS['mpapi_match_history_view_replay_' .. run.id] = function()
		G.FUNCS.exit_overlay_menu()
		MPAPI.playback.launch(run.modId, run.id)
	end

	return {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.05, r = 0.1, colour = G.C.L_BLACK, emboss = 0.05 },
		nodes = {
			{ n = G.UIT.C, config = { align = 'cl', minw = 2.2, padding = 0.05 }, nodes = {
				{ n = G.UIT.T, config = { text = format_run_date(run), scale = 0.32, colour = G.C.UI.TEXT_LIGHT } },
			} },
			{ n = G.UIT.C, config = { align = 'cl', minw = 2.2, padding = 0.05 }, nodes = {
				{ n = G.UIT.T, config = { text = tostring(run.lobbyCode or '??????'), scale = 0.32, colour = G.C.UI.TEXT_LIGHT } },
			} },
			{ n = G.UIT.C, config = { align = 'cl', minw = 2, padding = 0.05 }, nodes = {
				{ n = G.UIT.T, config = { text = status_label, scale = 0.32, colour = status_colour } },
			} },
			{ n = G.UIT.C, config = { align = 'cl', minw = 1.8, padding = 0.05 }, nodes = rating_label and {
				{ n = G.UIT.T, config = { text = rating_label, scale = 0.32, colour = rating_colour } },
			} or {} },
			{ n = G.UIT.C, config = { align = 'cm', padding = 0.05 }, nodes = {
				UIBox_button({
					label = { localize('b_view_log') },
					button = 'mpapi_match_history_view_log_' .. run.id,
					minw = 2, minh = 0.6, scale = 0.3, colour = G.C.BLUE,
				}),
			} },
			{ n = G.UIT.C, config = { align = 'cm', padding = 0.05 }, nodes = {
				MPAPI.disableable_button({
					label = { localize('b_view_replay') },
					button = 'mpapi_match_history_view_replay_' .. run.id,
					enabled = can_replay,
					minw = 2, minh = 0.6, scale = 0.3, colour = G.C.GREEN,
				}).node,
			} },
		},
	}
end

build_history_tab_content = function()
	local h = _state.history

	if h.loading then
		return { { n = G.UIT.R, config = { align = 'cm', minh = 2 }, nodes = {
			{ n = G.UIT.T, config = { text = localize('k_match_history_loading'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT } },
		} } }
	end

	if h.error then
		return {
			{ n = G.UIT.R, config = { align = 'cm', padding = 0.1 }, nodes = {
				{ n = G.UIT.T, config = { text = localize('k_match_history_error'), scale = 0.4, colour = G.C.RED } },
			} },
			{ n = G.UIT.R, config = { align = 'cm', padding = 0.1 }, nodes = {
				UIBox_button({ label = { localize('b_match_history_retry') }, button = 'mpapi_match_history_retry', minw = 3, minh = 0.6, scale = 0.35, colour = G.C.RED }),
			} },
		}
	end

	if #h.runs == 0 then
		return { { n = G.UIT.R, config = { align = 'cm', minh = 2 }, nodes = {
			{ n = G.UIT.T, config = { text = localize('k_match_history_empty'), scale = 0.4, colour = G.C.UI.TEXT_LIGHT } },
		} } }
	end

	-- Same column widths and padding as match_history_row, so the labels sit over their cells.
	local function header_cell(minw, key)
		return { n = G.UIT.C, config = { align = 'cl', minw = minw, padding = 0.05 }, nodes = {
			{ n = G.UIT.T, config = { text = localize(key), scale = 0.3, colour = QUIET_TEXT } },
		} }
	end
	local rows = { {
		n = G.UIT.R,
		config = { align = 'cl', padding = 0.05 },
		nodes = {
			header_cell(2.2, 'k_match_history_col_date'),
			header_cell(2.2, 'k_match_history_col_code'),
			header_cell(2, 'k_match_history_col_status'),
			header_cell(1.8, 'k_match_history_col_rating'),
		},
	} }
	local first = (h.page - 1) * HISTORY_ROWS_PER_PAGE + 1
	for i = first, math.min(#h.runs, first + HISTORY_ROWS_PER_PAGE - 1) do
		rows[#rows + 1] = match_history_row(h.runs[i])
	end

	rows[#rows + 1] = {
		n = G.UIT.R,
		config = { align = 'cm', padding = 0.1 },
		nodes = {
			MPAPI.disableable_button({
				label = { localize('b_match_history_prev') }, button = 'mpapi_match_history_prev_page',
				enabled = h.page > 1, minw = 1.8, minh = 0.6, scale = 0.3, colour = G.C.BLUE,
			}).node,
			{ n = G.UIT.C, config = { align = 'cm', padding = 0.1 }, nodes = {
				{ n = G.UIT.T, config = {
					text = localize('k_match_history_page_label') .. ' ' .. tostring(h.page),
					scale = 0.32, colour = G.C.UI.TEXT_LIGHT,
				} },
			} },
			MPAPI.disableable_button({
				label = { localize('b_match_history_next') }, button = 'mpapi_match_history_next_page',
				enabled = history_has_next_page(), minw = 1.8, minh = 0.6, scale = 0.3, colour = G.C.BLUE,
			}).node,
		},
	}

	return rows
end

-----------------------------
-- LOGIC FUNCTIONS
-----------------------------

-- Fetches the next server page (the first when nothing is fetched yet) onto
-- the end of _state.history.runs, then shows `page`.
fetch_history_page = function(page)
	_state.history.loading = true
	_state.history.error = nil
	account_overlay_inner:update()

	local h = _state.history
	local cursor = #h.runs > 0 and h.next_cursor or nil
	MPAPI.replay.list_mine({ cursor = cursor }, function(err, data)
		h.loading = false
		if err then
			h.error = err
		else
			for _, run in ipairs((data and data.runs) or {}) do
				h.runs[#h.runs + 1] = run
			end
			h.next_cursor = data and data.cursor
			h.page = math.max(1, math.min(page, math.ceil(#h.runs / HISTORY_ROWS_PER_PAGE)))
		end
		account_overlay_inner:update()
	end)
end

G.FUNCS.mpapi_account_select_tab = function(e)
	local tab = e.config and e.config.ref_table and e.config.ref_table.tab
	if not tab or tab == _state.tab then return end
	_state.tab = tab
	if tab == 'history' and #_state.history.runs == 0 and not _state.history.loading and not _state.history.error then
		fetch_history_page(1)
	else
		account_overlay_inner:update()
	end
end

G.FUNCS.mpapi_match_history_retry = function()
	-- Only the failed fetch is retried: the runs fetched before it are kept.
	local h = _state.history
	fetch_history_page(#h.runs > 0 and h.page + 1 or 1)
end

G.FUNCS.mpapi_match_history_prev_page = function()
	local h = _state.history
	if h.loading or h.page <= 1 then return end
	h.page = h.page - 1
	account_overlay_inner:update()
end

G.FUNCS.mpapi_match_history_next_page = function()
	local h = _state.history
	if h.loading or not history_has_next_page() then return end
	if #h.runs > h.page * HISTORY_ROWS_PER_PAGE then
		h.page = h.page + 1
		account_overlay_inner:update()
	else
		fetch_history_page(h.page + 1)
	end
end

G.FUNCS.mpapi_change_use_discord_name = function(args)
	local use_discord = args.to_key == 2
	MPAPI._internal.set_use_discord_name(use_discord, function(err, data)
		if err then
			MPAPI.sendWarnMessage('Failed to set display name preference: ' .. tostring(err))
			return
		end
		MPAPI.sendDebugMessage('Display name preference updated')
	end)
end

G.FUNCS.mpapi_unlink_discord = function(e)
	MPAPI._internal.unlink_discord(function(err, data)
		if err then
			MPAPI.sendWarnMessage('Discord unlink error: ' .. tostring(err))
			return
		end
		MPAPI.sendDebugMessage('Discord unlinked successfully')
	end)
end

-- Button press (not a toggle-widget callback, so there's no new_value handed
-- to us) -- flips the current local config value and re-renders so the
-- button's own label picks up the new "Chat: On"/"Chat: Off" text.
G.FUNCS.mpapi_chat_toggle = function(e)
	local new_value = not MPAPI.config.chat_enabled
	MPAPI._internal.config_set('chat_enabled', new_value)
	MPAPI.chat.on_config_changed(new_value)
	account_overlay_inner:update()
end

-- Arms the rebind: the next key press becomes the chat key (see
-- MPAPI.chat.capture_key). Pressing the button again cancels.
G.FUNCS.mpapi_chat_rebind = function(e)
	MPAPI.chat.rebinding = not MPAPI.chat.rebinding
	account_overlay_inner:update()
end

G.FUNCS.mpapi_link_discord = function(e)
	MPAPI._internal.get_discord_link_url(function(err, data)
		if err then
			MPAPI.sendWarnMessage('Discord link error: ' .. tostring(err))
			return
		end
		if data and data.url then
			MPAPI.sendDebugMessage('Opening Discord link URL')
			love.system.openURL(data.url)
		end
	end)
end

-----------------------------
-- GLOBAL UI ELEMENTS
-----------------------------

account_overlay_inner = MPAPI.ui_element(build_account_overlay_inner)
MPAPI.account_overlay = MPAPI.ui_element(create_UIBox_account_overlay)

-- Re-renders the open overlay's content in place when `tab` is the one shown
-- (any tab when nil), for a tab whose data arrived after it was built.
MPAPI._internal.refresh_account_overlay = function(tab)
	if tab == nil or tab == _state.tab then
		account_overlay_inner:update()
	end
end

-- Fresh-open entry point: resets the tab strip (and any stale Match History
-- page/error state) back to the Account tab. build_fn (build_account_overlay_inner)
-- has no way to tell a genuine fresh :as_overlay() open apart from an
-- in-place :update() triggered by an unrelated event (chat-enable completion,
-- connection-state changes -- see those call sites below), so the reset lives
-- here instead, in the one place that's ONLY ever called on a real open.
function MPAPI.open_account_overlay()
	-- Defense in depth: the account button that calls this is only supposed to
	-- exist on the main menu, but nothing structurally prevents a stray call
	-- (a stale button reference, a future caller) from reaching this while a
	-- run is live -- see the G.STAGE guard on MPAPI.anticheat.mark_server_verified
	-- (anticheat/launcher_channel.lua) for the race this class of bug came from.
	if G.STAGE ~= G.STAGES.MAIN_MENU then
		return
	end
	_state.tab = 'account'
	MPAPI.chat.rebinding = false
	_state.history = { page = 1, next_cursor = nil, loading = false, error = nil, runs = {} }
	MPAPI.account_overlay:as_overlay()
end
