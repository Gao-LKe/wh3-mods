PJ_ERROR_WRAPPING = PJ_ERROR_WRAPPING or {}
if PJ_ERROR_WRAPPING.is_wrapping_completed then return end

PJ_ERROR_WRAPPING.is_wrapping_completed = true
PJ_ERROR_WRAPPING.script_errors = PJ_ERROR_WRAPPING.script_errors or {}

if campaign_manager then
	-- add_first_tick_callback
	local orig_ftc = campaign_manager.add_first_tick_callback

	campaign_manager.add_first_tick_callback = function(self, fun)
		return orig_ftc(self, function()
			local success, result = pcall(fun)
			if not success then
				out("BIG FAT SCRIPT ERROR")
				out(tostring(result))
				table.insert(PJ_ERROR_WRAPPING.script_errors, tostring(result))
				out(tostring(debug.traceback()))
				return false
			end
			return result
		end)
	end

	-- callback
	local orig_cb = campaign_manager.callback

	campaign_manager.callback = function(self, fun, ...)
		local new_fun = function(...)
			local success, result = pcall(fun, ...)
			if not success then
					out("BIG FAT SCRIPT ERROR")
					out(tostring(result))
					table.insert(PJ_ERROR_WRAPPING.script_errors, tostring(result))
					out(tostring(debug.traceback()))
					return false
			end
			return result
		end

		orig_cb(self, new_fun, ...)
	end

	-- process_first_tick_callbacks
	local orig_pftc = campaign_manager.process_first_tick_callbacks

	local function wrap_up_each_callback(callback_list)
		for i = 1, #callback_list do
			local orig_callback = callback_list[i]
			callback_list[i] = function(...)
				local success, result = pcall(orig_callback, ...)
				if not success then
						out("BIG FAT SCRIPT ERROR")
						out(tostring(result))
						table.insert(PJ_ERROR_WRAPPING.script_errors, tostring(result))
						out(tostring(debug.traceback()))
						return false
				end
				return result
			end
		end;
	end;

	campaign_manager.process_first_tick_callbacks = function(self, ...)
		for _, callback in ipairs({
			self.pre_first_tick_callbacks,
			self.first_tick_callbacks_mp_new,
			self.first_tick_callbacks_mp_each,
			self.first_tick_callbacks_sp_new,
			self.first_tick_callbacks_sp_each,
			self.first_tick_callbacks,
			self.post_first_tick_callbacks
		}) do
			wrap_up_each_callback(callback)
		end


		orig_pftc(self, ...)
	end
end

local orig_al = core.add_listener

core.add_listener = function(self, listener_name, event_name, conditional, callback, ...)
	local new_conditional =
			type(conditional) == "function"
			and function(...)
							local success, result = pcall(conditional, ...)
							if not success then
									out("BIG FAT SCRIPT ERROR")
									out(tostring(result))
									out(tostring(debug.traceback()))
									return false
							end
							return result
					end
			or conditional

	local new_callback = function(...)
		local success, result = pcall(callback, ...)
		if not success then
			out("BIG FAT SCRIPT ERROR")
			out(tostring(result))
			out(tostring(debug.traceback()))
			return false
		end
		return result
	end
	return orig_al(self, listener_name, event_name, new_conditional, new_callback, ...)
end
