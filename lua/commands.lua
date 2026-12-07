---@private
---@param config Unpack.Config
---@return Unpack.Spec[], Unpack.Spec[]
local function get_specs(config)
	local plugin_fpaths = vim.fn.glob(config.opts.config_path .. config.opts.plugins_rpath .. "*.lua", true, true) ---@type string[]
	local deferred_specs, eager_specs = {}, {} ---@type Unpack.Spec[], Unpack.Spec[]

	---@private
	---@param _spec Unpack.Spec
	---@param _plugin_name string
	---@return boolean
	local function validate_spec(_spec, _plugin_name)
		if type(_spec.src) ~= "string" then
			vim.notify(("Invalid spec for %s, missing src"):format(_plugin_name), vim.log.levels.ERROR)
			return false
		end
		return true
	end

	---@private
	---@param _spec Unpack.Spec
	local function add_spec(_spec)
		if _spec.defer then
			deferred_specs[#deferred_specs + 1] = _spec
		else
			eager_specs[#eager_specs + 1] = _spec
		end
	end

	for _, plugin_fpath in ipairs(plugin_fpaths) do
		local plugin_name = vim.fn.fnamemodify(plugin_fpath, ":t:r")
		local success, spec = pcall(require, "plugins." .. plugin_name) ---@type boolean, Unpack.Spec

		if not success then
			vim.notify(("Failed to load plugin spec for %s"):format(plugin_name), vim.log.levels.ERROR)
		elseif type(spec) ~= "table" then
			vim.notify(("Invalid spec for %s, not a table"):format(plugin_name), vim.log.levels.ERROR)
		else
			if type(spec.dependencies) == "table" then
				for _, dep in ipairs(spec.dependencies) do
					if validate_spec(dep, plugin_name) then
						add_spec(dep)
					end
				end
			end

			if validate_spec(spec, plugin_name) then
				add_spec(spec)
			end
		end
	end

	--- Stable sort by priority (insertion sort). table.sort is unstable
	---@private
	---@param specs Unpack.Spec[]
	local function sort_by_priority(specs)
		---@param spec Unpack.Spec
		---@return number
		local function get_prio(spec)
			return type(spec.priority) == "number" and spec.priority or 50
		end

		for i = 2, #specs do
			local current = specs[i]
			local current_prio = get_prio(current)
			local j = i - 1
			while j >= 1 and get_prio(specs[j]) > current_prio do
				specs[j + 1] = specs[j]
				j = j - 1
			end
			specs[j + 1] = current
		end
	end

	sort_by_priority(deferred_specs)
	sort_by_priority(eager_specs)

	return deferred_specs, eager_specs
end

---@private
---@param specs Unpack.Spec[]
---@param config Unpack.Config
local function load_specs(specs, config)
	vim.pack.add(specs, config.opts.add_options)

	for _, spec in ipairs(specs) do
		if type(spec.config) == "function" then
			spec.config()
		end
	end
end

local M = {} ---@class Unpack.Commands

---@param data table
M.build = function(data)
	if
		type(data.spec.data) ~= "table"
		or type(data.spec.data.build) ~= "string"
		or data.spec.data.build:is_empty_or_whitespace()
	then
		return
	end

	local build = vim.trim(data.spec.data.build)
	vim.notify(("Building %s..."):format(data.spec.name), vim.log.levels.WARN)

	local ok
	if build:sub(1, 1) == ":" then
		if not data.active then
			vim.cmd.packadd(data.spec.name)
		end
		ok = pcall(vim.cmd, build:sub(2))
	else
		local response = vim.system({ build }, { cwd = data.path }):wait()
		ok = response.code == 0
	end

	vim.notify(
		("Build %s for %s"):format(ok and "successful" or "failed", data.spec.name),
		ok and vim.log.levels.INFO or vim.log.levels.ERROR
	)
end
M.clean = function()
	local config = require("config")
	local packages_to_delete = {} ---@type string[]

	for _, plug_data in ipairs(vim.pack.get(nil, { info = false })) do
		if plug_data.spec.name ~= config.opts.unpack_package and not plug_data.active then
			packages_to_delete[#packages_to_delete + 1] = plug_data.spec.name
		end
	end

	vim.pack.del(packages_to_delete)
end
---@param config Unpack.Config
M.load = function(config)
	local deferred_specs, eager_specs = get_specs(config)

	load_specs(eager_specs, config)
	vim.schedule(function()
		load_specs(deferred_specs, config)
	end)
end
M.update = function()
	vim.pack.update(nil, require("config").opts.update_options)
end

return M
