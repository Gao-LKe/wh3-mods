-- script/army_templates/store.lua
-- 跨存档纯文本模板存储（游戏根目录 army_templates.txt，按种族 culture 分组）

local M = {}

local CONFIG_FILE = "army_templates.txt"
local templates = {} -- { { id = number, culture = string, name = string, units = { { key = string, count = number }, ... }, total = number }, ... }
local next_id = 1

local function log(msg)
    if out then
        out("ArmyTemplates[Store]: " .. tostring(msg))
    end
end

local function sanitize_field(s)
    s = tostring(s or "")
    s = s:gsub("[\t\r\n]+", " ")
    s = s:match("^%s*(.-)%s*$") or ""
    return s
end

local function calc_total(units)
    local total = 0
    for _, item in ipairs(units) do
        total = total + (tonumber(item.count) or 0)
    end
    return total
end

local function serialize_units(units)
    local parts = {}
    for _, item in ipairs(units) do
        local k = sanitize_field(item.key):gsub("[,=]", "")
        local c = math.floor(tonumber(item.count) or 0)
        if k ~= "" and c > 0 then
            table.insert(parts, k .. "=" .. tostring(c))
        end
    end
    return table.concat(parts, ",")
end

local function parse_units(str)
    local units = {}
    if type(str) ~= "string" or str == "" then
        return units
    end
    for token in str:gmatch("[^,]+") do
        local k, c_str = token:match("^%s*([^=%s]+)%s*=%s*(%d+)%s*$")
        local c = tonumber(c_str)
        if k and c and c > 0 then
            table.insert(units, { key = k, count = c })
        end
    end
    return units
end

function M.load()
    templates = {}
    next_id = 1

    if not io or not io.open then
        log("io.open 不可用，无法读取模板文件")
        return false
    end

    local ok, err = pcall(function()
        local f = io.open(CONFIG_FILE, "r")
        if not f then
            return
        end
        local first_line = true
        for line in f:lines() do
            if first_line then
                line = line:gsub("^\239\187\191", "")
                first_line = false
            end
            local trimmed = line:match("^%s*(.-)%s*$")
            if trimmed and trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
                local id_s, culture, name, units_s = trimmed:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t(.*)$")
                local id = tonumber(id_s)
                if id and culture and culture ~= "" and name and name ~= "" then
                    local units = parse_units(units_s)
                    if #units > 0 then
                        table.insert(templates, {
                            id = id,
                            culture = culture,
                            name = name,
                            units = units,
                            total = calc_total(units),
                        })
                        if id >= next_id then
                            next_id = id + 1
                        end
                    end
                end
            end
        end
        f:close()
    end)

    if not ok then
        log("读取模板文件异常: " .. tostring(err))
        return false
    end

    log("已加载模板数: " .. tostring(#templates))
    return true
end

function M.save()
    if not io or not io.open then
        log("io.open 不可用，无法写入模板文件")
        return false
    end

    local ok, err = pcall(function()
        local f = assert(io.open(CONFIG_FILE, "w"))
        f:write("# ArmyTemplates v1 (UTF-8, tab-separated)\n")
        f:write("# Format: id<TAB>culture<TAB>name<TAB>unit_key=count,unit_key=count\n")
        for _, tpl in ipairs(templates) do
            local line = table.concat({
                tostring(tpl.id),
                sanitize_field(tpl.culture),
                sanitize_field(tpl.name),
                serialize_units(tpl.units),
            }, "\t")
            f:write(line .. "\n")
        end
        f:close()
    end)

    if not ok then
        log("写入模板文件失败: " .. tostring(err))
        return false
    end
    return true
end

function M.list_by_culture(culture)
    local result = {}
    if not culture or culture == "" then
        return result
    end
    for _, tpl in ipairs(templates) do
        if tpl.culture == culture then
            table.insert(result, tpl)
        end
    end
    return result
end

function M.get_by_id(id)
    for _, tpl in ipairs(templates) do
        if tpl.id == id then
            return tpl
        end
    end
    return nil
end

function M.add(culture, name, units_ordered)
    culture = sanitize_field(culture)
    name = sanitize_field(name)
    if culture == "" or name == "" or type(units_ordered) ~= "table" or #units_ordered == 0 then
        return nil
    end

    local copied = {}
    for _, item in ipairs(units_ordered) do
        local k = sanitize_field(item.key)
        local c = math.floor(tonumber(item.count) or 0)
        if k ~= "" and c > 0 then
            table.insert(copied, { key = k, count = c })
        end
    end
    if #copied == 0 then
        return nil
    end

    -- 同种族同名模板直接覆盖更新
    for _, existing in ipairs(templates) do
        if existing.culture == culture and existing.name == name then
            existing.units = copied
            existing.total = calc_total(copied)
            M.save()
            return existing
        end
    end

    local tpl = {
        id = next_id,
        culture = culture,
        name = name,
        units = copied,
        total = calc_total(copied),
    }
    next_id = next_id + 1
    table.insert(templates, tpl)
    M.save()
    return tpl
end

function M.remove(id)
    for i, tpl in ipairs(templates) do
        if tpl.id == id then
            table.remove(templates, i)
            M.save()
            return true
        end
    end
    return false
end

function M.next_default_name(culture, lord_name, is_zh)
    local list = M.list_by_culture(culture)
    local idx = #list + 1
    local prefix = sanitize_field(lord_name)
    if is_zh then
        if prefix ~= "" then
            return prefix .. " 模板 #" .. tostring(idx)
        end
        return "军队模板 #" .. tostring(idx)
    else
        if prefix ~= "" then
            return prefix .. " Template #" .. tostring(idx)
        end
        return "Army Template #" .. tostring(idx)
    end
end

return M
