-- 轻量无依赖纯 Lua JSON 编解码库
-- 兼容 Lua 5.1 ~ 5.5，UTF-8 中文字符串原样透传。
-- 编码规则：
--   * 连续 1..n 整数键的表编码为数组，其余编码为对象；
--   * 对象键统一转为字符串（数字键 "1"、"2"，布尔键 "true"/"false"）；
--   * 空表编码为 {}；函数等不支持类型抛错；
--   * 字符串转义 ", \, 控制字符，非 ASCII 的 UTF-8 字节原样输出。
-- 解码规则：
--   * decode(str) 成功返回 value, nil；失败返回 nil, err（不抛错）；
--   * 支持 \" \\ \/ \b \f \n \r \t \uXXXX（含代理对 -> UTF-8）。
-- 注意：本文件不使用 Lua 字符串查找函数（避免被整合包覆写污染），
-- 字符串扫描全部使用 string.byte / string.sub / string.match。

local M = {}

local function is_array(t)
  local count = 0
  local max = 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
      return false
    end
    if k > max then max = k end
    count = count + 1
  end
  return count > 0 and max == count
end

local function encode_number(n)
  if n - n ~= 0 then
    return "null"
  end
  if n == 0 then
    return "0"
  end
  if n == math.floor(n) and math.abs(n) < 1e15 then
    return string.format("%.0f", n)
  end
  return string.format("%.14g", n)
end

local function encode_string(s)
  local out = { '"' }
  local len = #s
  for i = 1, len do
    local b = string.byte(s, i)
    if b == 34 then
      out[#out + 1] = '\\"'
    elseif b == 92 then
      out[#out + 1] = '\\\\'
    elseif b == 8 then
      out[#out + 1] = '\\b'
    elseif b == 12 then
      out[#out + 1] = '\\f'
    elseif b == 10 then
      out[#out + 1] = '\\n'
    elseif b == 13 then
      out[#out + 1] = '\\r'
    elseif b == 9 then
      out[#out + 1] = '\\t'
    elseif b < 32 then
      out[#out + 1] = string.format('\\u%04x', b)
    else
      out[#out + 1] = string.sub(s, i, i)
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function key_to_string(k)
  local tk = type(k)
  if tk == "string" then
    return k
  elseif tk == "number" then
    if k == math.floor(k) then
      return string.format("%.0f", k)
    end
    return string.format("%.14g", k)
  elseif tk == "boolean" then
    return k and "true" or "false"
  end
  return tostring(k)
end

local function encode_value(v, seen)
  local tv = type(v)
  if tv == "nil" then
    return "null"
  elseif tv == "boolean" then
    return v and "true" or "false"
  elseif tv == "number" then
    return encode_number(v)
  elseif tv == "string" then
    return encode_string(v)
  elseif tv == "table" then
    if seen[v] then
      error("json.encode: circular reference")
    end
    seen[v] = true
    local result
    if is_array(v) then
      local parts = {}
      for i = 1, #v do
        parts[i] = encode_value(v[i], seen)
      end
      result = "[" .. table.concat(parts, ",") .. "]"
    else
      local entries = {}
      for k in pairs(v) do
        entries[#entries + 1] = { ks = key_to_string(k), k = k }
      end
      table.sort(entries, function(a, b)
        return a.ks < b.ks
      end)
      local parts = {}
      for i = 1, #entries do
        local e = entries[i]
        parts[i] = encode_string(e.ks) .. ":" .. encode_value(v[e.k], seen)
      end
      result = "{" .. table.concat(parts, ",") .. "}"
    end
    seen[v] = nil
    return result
  end
  error("json.encode: unsupported type " .. tv)
end

function M.encode(val)
  return encode_value(val, {})
end

-- ---------------- 解码器 ----------------

local src = ""
local src_len = 0
local pos = 1

local function decode_error(msg, at)
  error(string.format("json.decode: %s at position %d", msg, at or pos), 0)
end

local function utf8_char(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(
      0xC0 + math.floor(cp / 0x40),
      0x80 + (cp % 0x40)
    )
  elseif cp < 0x10000 then
    return string.char(
      0xE0 + math.floor(cp / 0x1000),
      0x80 + (math.floor(cp / 0x40) % 0x40),
      0x80 + (cp % 0x40)
    )
  end
  return string.char(
    0xF0 + math.floor(cp / 0x40000),
    0x80 + (math.floor(cp / 0x1000) % 0x40),
    0x80 + (math.floor(cp / 0x40) % 0x40),
    0x80 + (cp % 0x40)
  )
end

local function skip_ws()
  while pos <= src_len do
    local b = string.byte(src, pos)
    if b == 32 or b == 9 or b == 10 or b == 13 then
      pos = pos + 1
    else
      break
    end
  end
end

local function parse_string()
  pos = pos + 1 -- skip opening quote
  local chunks = {}
  local start = pos
  while true do
    if pos > src_len then
      decode_error("unterminated string")
    end
    local b = string.byte(src, pos)
    if b == 34 then
      chunks[#chunks + 1] = string.sub(src, start, pos - 1)
      pos = pos + 1
      return table.concat(chunks)
    elseif b == 92 then
      if pos > start then
        chunks[#chunks + 1] = string.sub(src, start, pos - 1)
      end
      pos = pos + 1
      if pos > src_len then
        decode_error("unterminated escape")
      end
      local e = string.byte(src, pos)
      if e == 34 then
        chunks[#chunks + 1] = '"'
        pos = pos + 1
      elseif e == 92 then
        chunks[#chunks + 1] = "\\"
        pos = pos + 1
      elseif e == 47 then
        chunks[#chunks + 1] = "/"
        pos = pos + 1
      elseif e == 98 then
        chunks[#chunks + 1] = "\b"
        pos = pos + 1
      elseif e == 102 then
        chunks[#chunks + 1] = "\f"
        pos = pos + 1
      elseif e == 110 then
        chunks[#chunks + 1] = "\n"
        pos = pos + 1
      elseif e == 114 then
        chunks[#chunks + 1] = "\r"
        pos = pos + 1
      elseif e == 116 then
        chunks[#chunks + 1] = "\t"
        pos = pos + 1
      elseif e == 117 then
        local hex = string.sub(src, pos + 1, pos + 4)
        if #hex < 4 or not hex:match("^%x%x%x%x$") then
          decode_error("invalid unicode escape")
        end
        local cp = tonumber(hex, 16)
        pos = pos + 5
        if cp >= 0xD800 and cp <= 0xDBFF then
          if string.sub(src, pos, pos + 1) == "\\u" then
            local hex2 = string.sub(src, pos + 2, pos + 5)
            if #hex2 == 4 and hex2:match("^%x%x%x%x$") then
              local low = tonumber(hex2, 16)
              if low >= 0xDC00 and low <= 0xDFFF then
                cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                pos = pos + 6
              end
            end
          end
        end
        chunks[#chunks + 1] = utf8_char(cp)
      else
        decode_error("invalid escape sequence")
      end
      start = pos
    elseif b < 32 then
      decode_error("control character in string")
    else
      pos = pos + 1
    end
  end
end

local function parse_number()
  local start = pos
  while pos <= src_len do
    local b = string.byte(src, pos)
    if (b >= 48 and b <= 57)
      or b == 45 or b == 43 or b == 46
      or b == 101 or b == 69 then
      pos = pos + 1
    else
      break
    end
  end
  local token = string.sub(src, start, pos - 1)
  local num = tonumber(token)
  if num == nil then
    decode_error("invalid number", start)
  end
  return num
end

local parse_value

local function parse_literal(lit, value)
  if string.sub(src, pos, pos + #lit - 1) ~= lit then
    decode_error("invalid literal")
  end
  pos = pos + #lit
  return value
end

local function parse_array()
  pos = pos + 1 -- skip [
  local arr = {}
  skip_ws()
  if pos <= src_len and string.byte(src, pos) == 93 then
    pos = pos + 1
    return arr
  end
  local idx = 0
  while true do
    idx = idx + 1
    arr[idx] = parse_value()
    skip_ws()
    if pos > src_len then
      decode_error("unterminated array")
    end
    local b = string.byte(src, pos)
    if b == 44 then
      pos = pos + 1
    elseif b == 93 then
      pos = pos + 1
      break
    else
      decode_error("expected ',' or ']'")
    end
  end
  return arr
end

local function parse_object()
  pos = pos + 1 -- skip {
  local obj = {}
  skip_ws()
  if pos <= src_len and string.byte(src, pos) == 125 then
    pos = pos + 1
    return obj
  end
  while true do
    skip_ws()
    if pos > src_len or string.byte(src, pos) ~= 34 then
      decode_error("expected string key")
    end
    local key = parse_string()
    skip_ws()
    if pos > src_len or string.byte(src, pos) ~= 58 then
      decode_error("expected ':'")
    end
    pos = pos + 1
    local val = parse_value()
    if val ~= nil then
      obj[key] = val
    end
    skip_ws()
    if pos > src_len then
      decode_error("unterminated object")
    end
    local b = string.byte(src, pos)
    if b == 44 then
      pos = pos + 1
    elseif b == 125 then
      pos = pos + 1
      break
    else
      decode_error("expected ',' or '}'")
    end
  end
  return obj
end

parse_value = function()
  skip_ws()
  if pos > src_len then
    decode_error("unexpected end of input")
  end
  local b = string.byte(src, pos)
  if b == 123 then
    return parse_object()
  elseif b == 91 then
    return parse_array()
  elseif b == 34 then
    return parse_string()
  elseif b == 116 then
    return parse_literal("true", true)
  elseif b == 102 then
    return parse_literal("false", false)
  elseif b == 110 then
    return parse_literal("null", nil)
  elseif b == 45 or (b >= 48 and b <= 57) then
    return parse_number()
  end
  decode_error("unexpected character")
end

local function parse_document(str)
  src = str
  src_len = #str
  pos = 1
  skip_ws()
  if pos > src_len then
    decode_error("empty input")
  end
  local value = parse_value()
  skip_ws()
  if pos <= src_len then
    decode_error("trailing characters")
  end
  return value
end

function M.decode(str)
  if type(str) ~= "string" then
    return nil, "json.decode: expected string"
  end
  local ok, result = pcall(parse_document, str)
  if not ok then
    return nil, result
  end
  return result, nil
end

return M
