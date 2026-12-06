-- Omaview-style controls for mpv, in the current Omarchy theme.
--
-- The layout copies Omaview's ControlsOverlay.qml: the title across the top and
-- the transport across the bottom over black gradients, an accent timeline
-- with chapter ticks and a time preview, an accent play button, and Omaview's
-- 24-unit stroked icons. With the controls put away (Tab) only a thin progress
-- line is left, which grows into the timeline near the bottom edge; a corner
-- card shows for a moment when something changes, and the volume and speed
-- show briefly in the middle.
--
-- Colors come from ~/.local/state/omarchy/current/theme/colors.toml and the
-- corner radius from Hyprland, re-read for every file. If the thumbfast script
-- is installed, the timeline preview shows frames as Omaview's does.

local mp = require "mp"
local utils = require "mp.utils"
local options = require "mp.options"

local opts = {
    font = "Adwaita Sans",
    mono = "monospace",
    colors = "~/.local/state/omarchy/current/theme/colors.toml",
    autohide = 3,
    start_hidden = true,
}
options.read_options(opts, "omaview")

---------------------------------------------------------------------------
-- Theme

local theme = { accent = "6e94b2", background = "141415", foreground = "cdcdcd", muted = "606079", radius = 4 }

local function load_theme()
    local f = io.open(mp.command_native({ "expand-path", opts.colors }), "r")
    if f then
        local t = {}
        for line in f:lines() do
            local k, v = line:match('^%s*([%w_]+)%s*=%s*"#(%x%x%x%x%x%x)')
            if k then t[k] = v:lower() end
        end
        f:close()
        theme.accent = t.accent or theme.accent
        theme.background = t.background or theme.background
        theme.foreground = t.foreground or theme.foreground
        theme.muted = t.color8 or theme.muted
    end
    local r = mp.command_native({
        name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { "hyprctl", "-j", "getoption", "decoration:rounding" },
    })
    if r and r.status == 0 then
        local j = utils.parse_json(r.stdout or "")
        if j and tonumber(j.int) then theme.radius = tonumber(j.int) end
    end
end

---------------------------------------------------------------------------
-- ASS drawing

local W, H, S = 1280, 720, 1   -- OSD size in pixels, and the HiDPI scale
local buf = {}
local fade = 1                  -- opacity applied to whatever is drawn next

local function px(v) return v * S end

local function bgr(hex) return hex:sub(5, 6) .. hex:sub(3, 4) .. hex:sub(1, 2) end

local function alpha(a)
    a = math.max(0, math.min(1, a * fade))
    return string.format("%02X", math.floor((1 - a) * 255 + 0.5))
end

local function esc(s)
    return (tostring(s):gsub("\\", "\\\239\187\160"):gsub("{", "\\{"):gsub("\n", " "))
end

local function f2(v) return string.format("%.2f", v) end

local function shape(path, color, a)
    buf[#buf + 1] = string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}%s",
        bgr(color), alpha(a), path)
end

local function rect_path(x, y, w, h, r)
    r = math.max(0, math.min(r or 0, w / 2, h / 2))
    if r < 0.5 then
        return string.format("m %s %s l %s %s %s %s %s %s",
            f2(x), f2(y), f2(x + w), f2(y), f2(x + w), f2(y + h), f2(x), f2(y + h))
    end
    local c = r * 0.4477 -- 1 - 0.5523, the cubic circle constant from the corner
    local x1, y1 = x + w, y + h
    return table.concat({
        "m", f2(x + r), f2(y),
        "l", f2(x1 - r), f2(y),
        "b", f2(x1 - c), f2(y), f2(x1), f2(y + c), f2(x1), f2(y + r),
        "l", f2(x1), f2(y1 - r),
        "b", f2(x1), f2(y1 - c), f2(x1 - c), f2(y1), f2(x1 - r), f2(y1),
        "l", f2(x + r), f2(y1),
        "b", f2(x + c), f2(y1), f2(x), f2(y1 - c), f2(x), f2(y1 - r),
        "l", f2(x), f2(y + r),
        "b", f2(x), f2(y + c), f2(x + c), f2(y), f2(x + r), f2(y),
    }, " ")
end

local function rect(x, y, w, h, color, a, r)
    if w <= 0 or h <= 0 then return end
    shape(rect_path(x, y, w, h, r), color, a)
end

local function circle(cx, cy, r, color, a)
    rect(cx - r, cy - r, 2 * r, 2 * r, color, a, r)
end

-- Qt's pixelSize is the em; libass sizes by line height, about 1.2 em.
local function text(x, y, an, str, size, color, a, opt)
    opt = opt or {}
    local clip = ""
    if opt.clip then
        clip = string.format("\\clip(%d,%d,%d,%d)", opt.clip[1], opt.clip[2], opt.clip[3], opt.clip[4])
    end
    buf[#buf + 1] = string.format("{\\an%d\\pos(%s,%s)\\fn%s\\fs%s\\b%d\\bord0\\shad0\\1c&H%s&\\1a&H%s&%s}%s",
        an, f2(x), f2(y), opt.mono and opts.mono or opts.font, f2(px(size) * 1.2),
        opt.weight or 400, bgr(color), alpha(a), clip, esc(str))
end

local function text_width(str, size, mono)
    local n = select(2, tostring(str):gsub("[^\128-\191]", ""))
    return n * px(size) * (mono and 0.6 or 0.56)
end

-- A black gradient, one pixel row per step. ASS alpha has only 256 levels, so
-- rows that come out at the same level are merged into one band: as smooth as
-- 8-bit alpha allows, with as few events as possible.
local function gradient(y0, h, a0, a1)
    local top, rows = math.floor(y0), math.ceil(h)
    local band_y, band_a = top, nil
    local function flush(y)
        if band_a and band_a < 255 and y > band_y then
            buf[#buf + 1] = string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H000000&\\1a&H%02X&\\p1}%s",
                band_a, rect_path(0, band_y, W, y - band_y, 0))
        end
    end
    for i = 0, rows - 1 do
        local a = a0 + (a1 - a0) * (i + 0.5) / rows
        a = math.max(0, math.min(1, a * fade))
        local level = math.floor((1 - a) * 255 + 0.5)
        if level ~= band_a then
            flush(top + i)
            band_y, band_a = top + i, level
        end
    end
    flush(top + rows)
end

---------------------------------------------------------------------------
-- Omaview's icons: 24 units, stroked 2 wide with round ends; play, pause,
-- back and fwd are filled too. Arcs are written as curves (C) or circles (O).

local ICONS = {
    play = "M7 4 L20 12 L7 20 Z",
    pause = "M7 4 L10 4 L10 20 L7 20 Z M14 4 L17 4 L17 20 L14 20 Z",
    back = "M11 6 L4 12 L11 18 Z M20 6 L13 12 L20 18 Z",
    fwd = "M13 6 L20 12 L13 18 Z M4 6 L11 12 L4 18 Z",
    prev = "M6 5 L6 19 M19 5 L9 12 L19 19 Z",
    next = "M18 5 L18 19 M5 5 L15 12 L5 19 Z",
    volume = "M4 9 L8 9 L13 5 L13 19 L8 15 L4 15 Z M16 9 C17.5 10.5 17.5 13.5 16 15 M18.5 6.5 C21.5 9.5 21.5 14.5 18.5 17.5",
    mute = "M4 9 L8 9 L13 5 L13 19 L8 15 L4 15 Z M17 9 L22 14 M22 9 L17 14",
    subs = "M3 5 L21 5 L21 19 L3 19 Z M6 12 L10 12 M12 12 L18 12 M6 15 L14 15 M16 15 L18 15",
    audio = "O9 18 3 M12 18 L12 4 L19 6 L19 9 L12 7",
    full = "M4 9 L4 4 L9 4 M15 4 L20 4 L20 9 M20 15 L20 20 L15 20 M9 20 L4 20 L4 15",
    unfull = "M9 4 L9 9 L4 9 M20 9 L15 9 L15 4 M15 20 L15 15 L20 15 M4 15 L9 15 L9 20",
    loop = "M4 11 L4 10 C4 8.34 5.34 7 7 7 L20 7 M16 3 L20 7 L16 11 M20 13 L20 14 C20 15.66 18.66 17 17 17 L4 17 M8 13 L4 17 L8 21",
    help = "O12 12 9 M9.5 9.5 C9.5 7.5 11.5 6.6 13.1 7.3 C14.8 8.1 14.9 10.6 13.2 11.7 C12.4 12.1 12 12.7 12 13.6 M12 16.8 L12 16.9",
    picture = "M3 5 L21 5 L21 19 L3 19 Z M3 16 L9 11 L13 15 L16 12 L21 16",
}
local FILLED = { play = true, pause = true, back = true, fwd = true }
local parsed = {}

local function parse_icon(d)
    local subs, cur = {}, nil
    for cmd, args in d:gmatch("([MLCZO])([^MLCZO]*)") do
        local n = {}
        for v in args:gmatch("[-%d%.]+") do n[#n + 1] = tonumber(v) end
        if cmd == "M" then
            cur = { pts = { { n[1], n[2] } } }
            subs[#subs + 1] = cur
        elseif cmd == "L" then
            cur.pts[#cur.pts + 1] = { n[1], n[2] }
        elseif cmd == "C" then
            local p0 = cur.pts[#cur.pts]
            for i = 1, 8 do
                local t = i / 8
                local u = 1 - t
                cur.pts[#cur.pts + 1] = {
                    u ^ 3 * p0[1] + 3 * u ^ 2 * t * n[1] + 3 * u * t ^ 2 * n[3] + t ^ 3 * n[5],
                    u ^ 3 * p0[2] + 3 * u ^ 2 * t * n[2] + 3 * u * t ^ 2 * n[4] + t ^ 3 * n[6],
                }
            end
        elseif cmd == "Z" then
            cur.closed = true
        elseif cmd == "O" then
            cur = { pts = {}, closed = true }
            for i = 0, 23 do
                local ang = i / 24 * 2 * math.pi
                cur.pts[#cur.pts + 1] = { n[1] + n[3] * math.cos(ang), n[2] + n[3] * math.sin(ang) }
            end
            subs[#subs + 1] = cur
        end
    end
    return subs
end

-- Each segment is drawn as its own zero-area path, so libass's border strokes
-- it evenly on both sides, the way Qt strokes the icon.
local function icon(name, x, y, size, color, a)
    parsed[name] = parsed[name] or parse_icon(ICONS[name])
    local s = size / 24
    local fill, stroke = {}, {}
    local function P(pt) return f2(x + pt[1] * s) .. " " .. f2(y + pt[2] * s) end
    for _, sp in ipairs(parsed[name]) do
        local p = sp.pts
        if FILLED[name] and sp.closed then
            fill[#fill + 1] = "m " .. P(p[1])
            for i = 2, #p do fill[#fill + 1] = "l " .. P(p[i]) end
        end
        for i = 1, #p - 1 do stroke[#stroke + 1] = "m " .. P(p[i]) .. " l " .. P(p[i + 1]) end
        if sp.closed and #p > 2 then stroke[#stroke + 1] = "m " .. P(p[#p]) .. " l " .. P(p[1]) end
    end
    if #fill > 0 then shape(table.concat(fill, " "), color, a) end
    buf[#buf + 1] = string.format("{\\an7\\pos(0,0)\\shad0\\bord%s\\1a&HFF&\\3c&H%s&\\3a&H%s&\\p1}%s",
        f2(s), bgr(color), alpha(a), table.concat(stroke, " "))
end

---------------------------------------------------------------------------
-- State

local state = {
    shown = not opts.start_hidden,
    mx = -1, my = -1, hover = false,
    last_move = 0,
    drag = nil,             -- the hit area being dragged
    pressed_empty = false,
    seek_fraction = -1,     -- where a timeline drag is
    corner_until = 0,
    level_until = 0,
    level = nil,            -- { value =, label = } or { message = }
    thumb = nil,            -- thumbfast's info
    thumb_shown = false,
}
local hits = {}
local last_data = nil

local function now() return mp.get_time() end

local function clock(sec)
    local total = math.max(0, math.floor(sec or 0))
    local h, m, s = math.floor(total / 3600), math.floor(total / 60) % 60, total % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%02d:%02d", m, s)
end

local LANGS = {
    en = "English", eng = "English", ja = "Japanese", jpn = "Japanese", fr = "French", fre = "French", fra = "French",
    de = "German", ger = "German", deu = "German", es = "Spanish", spa = "Spanish", it = "Italian", ita = "Italian",
    pt = "Portuguese", por = "Portuguese", ru = "Russian", rus = "Russian", zh = "Chinese", chi = "Chinese",
    zho = "Chinese", ko = "Korean", kor = "Korean", hi = "Hindi", hin = "Hindi", si = "Sinhala", sin = "Sinhala",
    ta = "Tamil", tam = "Tamil", ar = "Arabic", ara = "Arabic", nl = "Dutch", dut = "Dutch", sv = "Swedish",
    swe = "Swedish", da = "Danish", dan = "Danish", pl = "Polish", pol = "Polish", tr = "Turkish", tur = "Turkish",
}

local function track_label(t, n)
    if not t then return nil end
    if t.lang and t.lang ~= "" then return LANGS[t.lang:lower()] or t.lang end
    if t.title and t.title ~= "" then return t.title end
    return "Track " .. (t.id or n or 1)
end

local function count_tracks(kind)
    local n = 0
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        if t.type == kind then n = n + 1 end
    end
    return n
end

local function show_level(l)
    state.level = l
    state.level_until = now() + 2
end

local function poke_corner() state.corner_until = now() + 2 end

---------------------------------------------------------------------------
-- Controls

local function add_hit(x, y, w, h, t)
    t.x, t.y, t.w, t.h = x, y, w, h
    hits[#hits + 1] = t
    return t
end

local function inside(x, y, w, h)
    return state.hover and state.mx >= x and state.mx < x + w and state.my >= y and state.my < y + h
end

-- An Omaview ControlButton. Returns its width; `right` lays it out leftwards.
local function button(b)
    local labelled = b.text ~= nil and b.text ~= ""
    local h = px(b.primary and 46 or (labelled and 30 or 36))
    local isize = px(b.primary and 20 or (labelled and 14 or 18))
    local tw = labelled and math.min(text_width(b.text, 13), px(160)) or 0
    local w = labelled and ((b.icon and isize + px(7) or 0) + tw + px(20)) or h
    local x = b.right and (b.x - w) or b.x
    local y = b.cy - h / 2
    local hovered = inside(x, y, w, h)
    local r = math.min(4, theme.radius) * S
    if b.primary then
        rect(x, y, w, h, theme.accent, 1, r)
    elseif hovered then
        rect(x, y, w, h, "ffffff", 0.12, r)
    end
    local ix = labelled and (x + px(10)) or (x + (w - isize) / 2)
    if b.icon then
        local color = b.primary and theme.background or b.checked and theme.accent
            or (b.subtle and not hovered) and "9a9aa0" or "e6e6ea"
        icon(b.icon, ix, b.cy - isize / 2, isize, color, 1)
    end
    if labelled then
        local tx = b.icon and (ix + isize + px(7)) or (x + px(10))
        text(tx, b.cy, 4, b.text, 13, "e6e6ea", 1, { clip = { tx, y, tx + tw, y + h } })
    end
    add_hit(x, y, w, h, { action = b.action })
    return w
end

local function fraction()
    local dur = mp.get_property_number("duration", 0)
    if dur <= 0 then return 0 end
    return math.min(1, (mp.get_property_number("time-pos", 0) or 0) / dur)
end

local function chapter_at(t)
    local name = ""
    for _, c in ipairs(mp.get_property_native("chapter-list") or {}) do
        if c.time <= t then name = c.title or "" end
    end
    return name
end

local function clear_thumb()
    if state.thumb_shown then
        mp.commandv("script-message-to", "thumbfast", "clear")
        state.thumb_shown = false
    end
end

-- The timeline: a line when bare, a scrubber with a preview when expanded.
local function timeline(x0, x1, bottom, expanded)
    local dur = mp.get_property_number("duration", 0)
    local seekable = mp.get_property_native("seekable") and dur > 0
    if not seekable then
        clear_thumb()
        return
    end
    local w = x1 - x0
    local shown = state.seek_fraction >= 0 and state.seek_fraction or fraction()
    local th = px(expanded and 5 or 3)
    local ty = bottom - px(expanded and 10 or 0) - th
    rect(x0, ty, w, th, "ffffff", expanded and 0.22 or 0.14)
    rect(x0, ty, w * shown, th, theme.accent, 1)
    if not expanded then
        clear_thumb()
        return
    end
    for _, c in ipairs(mp.get_property_native("chapter-list") or {}) do
        if c.time > 0 then rect(x0 + w * c.time / dur - px(1), ty, px(2), th, "000000", 0.7) end
    end
    circle(x0 + w * shown, ty + th / 2, px(7), theme.accent, 1)

    local hit_y = bottom - px(28) - px(8)
    add_hit(x0, hit_y, w, bottom - hit_y, {
        drag = function(mx, done)
            local f = math.max(0, math.min(1, (mx - x0) / w))
            if done then
                mp.commandv("seek", f * 100, "absolute-percent")
                state.seek_fraction = -1
            else
                state.seek_fraction = f
            end
        end,
    })

    -- The preview, where the pointer is (or the drag), never the playhead.
    local at = -1
    if state.seek_fraction >= 0 then
        at = state.seek_fraction
    elseif inside(x0, hit_y, w, bottom - hit_y) then
        at = math.max(0, math.min(1, (state.mx - x0) / w))
    end
    if at < 0 then
        clear_thumb()
        return
    end
    local t = at * dur
    local chapter = chapter_at(t)
    local label = clock(t) .. (chapter ~= "" and ("  ·  " .. chapter) or "")
    local lw = text_width(label, 13, true) + px(16)
    local lh = px(13) * 1.2 + px(6)
    local thumb = state.thumb
    local tw, tht = 0, 0
    if thumb and thumb.available and not thumb.disabled and thumb.width and thumb.width > 0 then
        tw, tht = thumb.width, thumb.height
    end
    local cw = math.max(lw, tw)
    local cx = math.max(x0, math.min(x1 - cw, x0 + w * at - cw / 2))
    local ly = ty - px(14) - lh
    rect(cx + (cw - lw) / 2, ly, lw, lh, "000000", 0.8, math.min(4, theme.radius) * S)
    text(cx + cw / 2, ly + lh / 2, 5, label, 13, "ffffff", 1, { mono = true })
    if tw > 0 then
        local tx, ty2 = math.floor(cx + (cw - tw) / 2), math.floor(ly - px(6) - tht)
        mp.commandv("script-message-to", "thumbfast", "thumb", tostring(t), tostring(tx), tostring(ty2))
        state.thumb_shown = true
        local b = px(2)
        rect(tx - b, ty2 - b, tw + 2 * b, b, theme.accent, 1)
        rect(tx - b, ty2 + tht, tw + 2 * b, b, theme.accent, 1)
        rect(tx - b, ty2, b, tht, theme.accent, 1)
        rect(tx + tw, ty2, b, tht, theme.accent, 1)
    end
end

local function draw_controls()
    local m = px(22)
    local roomy, medium = W / S >= 900, W / S >= 720
    local fullscreen = mp.get_property_native("fullscreen")
    local is_image = mp.get_property_native("current-tracks/video/image")
    local count = mp.get_property_number("playlist-count", 1)

    gradient(0, px(120), 0.75, 0)
    gradient(H - px(200), px(200), 0, 0.85)

    -- Top: the title, and quiet buttons on the right.
    local top_cy = m + px(18)
    local rx = W - m
    rx = rx - button({ x = rx, right = true, cy = top_cy, icon = "help", subtle = true,
        action = function() mp.command("script-binding stats/display-page-4-toggle") end }) - px(12)
    local title = mp.get_property("media-title", "")
    text(m, top_cy, 4, title, 17, "ffffff", 1,
        { weight = 500, clip = { m, 0, math.min(rx, W - px(140)), px(120) } })

    -- Bottom: the timeline above the transport.
    local row_cy = H - m - px(23)
    local x = m
    local gap = px(6)
    if not is_image then
        timeline(m, W - m, H - m - px(46) - px(12), true)
    end

    if count > 1 then
        x = x + button({ x = x, cy = row_cy, icon = "prev", action = function() mp.command("no-osd playlist-prev") end }) + gap
    end
    if is_image then
        local pos = mp.get_property_number("playlist-pos", 0) + 1
        if count > 1 then
            local s = string.format("%d of %d", pos, count)
            text(x + px(4), row_cy, 4, s, 13, "ffffff", 1)
            x = x + text_width(s, 13) + px(8) + gap
        end
    else
        local paused = mp.get_property_native("pause")
        x = x + button({ x = x, cy = row_cy, primary = true, icon = paused and "play" or "pause",
            action = function() mp.command("no-osd cycle pause") end }) + gap
    end
    if count > 1 then
        x = x + button({ x = x, cy = row_cy, icon = "next", action = function() mp.command("no-osd playlist-next") end }) + gap
    end
    if not is_image then
        local seekable = mp.get_property_native("seekable")
        if seekable and medium then
            x = x + button({ x = x, cy = row_cy, icon = "back", action = function() mp.command("no-osd seek -5") end }) + gap
            x = x + button({ x = x, cy = row_cy, icon = "fwd", action = function() mp.command("no-osd seek 5") end }) + gap
        end
        local vol = mp.get_property_number("volume", 100)
        local muted = mp.get_property_native("mute")
        local maxv = mp.get_property_number("volume-max", 150)
        x = x + button({ x = x, cy = row_cy, icon = (muted or vol == 0) and "mute" or "volume",
            action = function() mp.command("no-osd cycle mute") end }) + gap
        if roomy then
            local vw, vh = px(90), px(20)
            local bar_y = row_cy - px(2)
            rect(x, bar_y, vw, px(4), "ffffff", 0.2)
            rect(x, bar_y, vw * (muted and 0 or vol / maxv), px(4), "ffffff", 1)
            if maxv > 100 then
                rect(x + vw * 100 / maxv - px(1), row_cy - px(5), px(2), px(10), "ffffff", 0.6)
            end
            local vx = x
            add_hit(x, row_cy - vh / 2, vw, vh, {
                drag = function(mx)
                    local f = math.max(0, math.min(1, (mx - vx) / vw))
                    mp.set_property_number("volume", math.floor(f * maxv + 0.5))
                end,
            })
            x = x + vw + gap
        end
        local dur = mp.get_property_number("duration", 0)
        local pos = mp.get_property_number("time-pos", 0) or 0
        local s = dur > 0 and (clock(pos) .. "  /  " .. clock(dur)) or clock(pos)
        text(x + px(10), row_cy, 4, s, 13, "ffffff", 1, { mono = true })
    end

    -- Right side, laid out from the edge.
    rx = W - m
    rx = rx - button({ x = rx, right = true, cy = row_cy, icon = fullscreen and "unfull" or "full",
        action = function() mp.command("no-osd cycle fullscreen") end }) - gap
    if not is_image then
        if count_tracks("audio") > 1 and roomy then
            rx = rx - button({ x = rx, right = true, cy = row_cy, icon = "audio",
                text = track_label(mp.get_property_native("current-tracks/audio")) or "Off",
                action = function() mp.command("no-osd cycle audio") end }) - gap
        end
        if count_tracks("sub") > 0 and medium then
            rx = rx - button({ x = rx, right = true, cy = row_cy, icon = "subs",
                text = track_label(mp.get_property_native("current-tracks/sub")) or "Off",
                action = function() mp.command("no-osd cycle sub") end }) - gap
        end
        local rate = mp.get_property_number("speed", 1)
        if medium or rate ~= 1 then
            local r = (rate * 4 % 4 == 0) and string.format("%d×", rate) or string.format("%.2f×", rate)
            rx = rx - button({ x = rx, right = true, cy = row_cy, text = r,
                action = function()
                    local cur = mp.get_property_number("speed", 1)
                    mp.set_property_number("speed", cur >= 2 and 1 or cur + 0.25)
                end }) - gap
        end
        local looping = mp.get_property("loop-file") ~= "no"
        if medium or looping then
            rx = rx - button({ x = rx, right = true, cy = row_cy, icon = "loop", checked = looping,
                action = function() mp.command("no-osd cycle-values loop-file inf no") end }) - gap
        end
    end
end

-- Bare: a thin line along the bottom (not in fullscreen), which grows into
-- the timeline when the pointer comes near the bottom edge.
local function draw_bare()
    local near = state.hover and state.my >= H - px(48)
    if state.seek_fraction >= 0 then near = true end
    if near then
        timeline(px(16), W - px(16), H - px(6), true)
    elseif not mp.get_property_native("fullscreen") then
        timeline(0, W, H, false)
    else
        clear_thumb()
    end
end

local function fade_for(until_t)
    local left = until_t - now()
    return math.max(0, math.min(1, left / 0.18))
end

-- The corner: playing or paused, the time, the file.
local function draw_corner()
    local paused = mp.get_property_native("pause")
    local is_image = mp.get_property_native("current-tracks/video/image")
    local f = fade_for(state.corner_until)
    if f <= 0 then return end
    fade = f
    local dur = mp.get_property_number("duration", 0)
    local pos = mp.get_property_number("time-pos", 0) or 0
    local status
    if is_image then
        status = string.format("%d / %d", mp.get_property_number("playlist-pos", 0) + 1, mp.get_property_number("playlist-count", 1))
    else
        status = dur > 0 and (clock(pos) .. " / " .. clock(dur)) or clock(pos)
    end
    local name = mp.get_property("filename", "")
    local nw = math.min(text_width(name, 13), W * 0.5)
    local iw, sp = px(14), px(12)
    local sw = text_width(status, 13, true)
    local w = iw + sp + sw + sp + nw + px(28)
    local h = px(40)
    local x, y = px(20), px(20)
    rect(x, y, w, h, theme.background, 0.85, math.min(4, theme.radius) * S)
    local cx, cy = x + px(14), y + h / 2
    icon(is_image and "picture" or (paused and "pause" or "play"), cx, cy - iw / 2, iw, theme.accent, 1)
    cx = cx + iw + sp
    text(cx, cy, 4, status, 13, theme.foreground, 1, { mono = true })
    cx = cx + sw + sp
    text(cx, cy, 4, name, 13, theme.muted, 1, { clip = { cx, y, cx + nw, y + h } })
    fade = 1
end

-- The volume and the speed, briefly in the middle.
local function draw_level()
    local f = fade_for(state.level_until)
    if f <= 0 or not state.level then return end
    fade = f
    local l = state.level
    local r = theme.radius * S
    if l.message then
        local w = math.min(W - px(40), text_width(l.message, 17) + px(52))
        local h = px(17) * 1.2 + px(32)
        rect((W - w) / 2, (H - h) / 2, w, h, theme.background, 0.85, r)
        text(W / 2, H / 2, 5, l.message, 17, theme.foreground, 1)
    else
        local vh, lh = px(28) * 1.2, px(13) * 1.2
        local ch = vh + px(8) + lh
        local w = math.max(text_width(l.value, 28) * 1.05, text_width(l.label, 13)) + px(52)
        local h = ch + px(32)
        local top = (H - h) / 2 + px(16)
        rect((W - w) / 2, (H - h) / 2, w, h, theme.background, 0.85, r)
        text(W / 2, top + vh / 2, 5, l.value, 28, theme.accent, 1, { weight = 600 })
        text(W / 2, top + vh + px(8) + lh / 2, 5, l.label, 13, theme.muted, 1)
    end
    fade = 1
end

local overlay = mp.create_osd_overlay("ass-events")

local function render()
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or h <= 0 then return end
    W, H = w, h
    S = mp.get_property_number("display-hidpi-scale", 1) or 1
    buf, hits = {}, {}

    if mp.get_property("path") then
        local controls_fade = 1
        if opts.autohide > 0 and state.shown then
            -- Resting on the bars or dragging keeps them; otherwise they
            -- fade out once the pointer has been still for `autohide`.
            local over = state.hover and (state.my < px(120) or state.my > H - px(130))
            if state.drag or over then state.last_move = now() end
            controls_fade = fade_for(state.last_move + opts.autohide)
            if controls_fade <= 0 then state.shown = false end
        end
        if state.shown then
            fade = controls_fade
            draw_controls()
            fade = 1
        else
            draw_bare()
            if now() < state.corner_until then draw_corner() end
        end
        if now() < state.level_until then draw_level() end
    else
        clear_thumb()
    end

    local data = table.concat(buf, "\n")
    if data ~= last_data or overlay.res_x ~= W or overlay.res_y ~= H then
        overlay.res_x, overlay.res_y = W, H
        overlay.data = data
        overlay:update()
        last_data = data
    end
end

---------------------------------------------------------------------------
-- Input

local function hit_at(x, y)
    for i = #hits, 1, -1 do
        local h = hits[i]
        if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then return h end
    end
end

mp.add_key_binding(nil, "click", function(e)
    local mx, my = state.mx, state.my
    if e.event == "down" or e.event == "press" then
        local h = hit_at(mx, my)
        if h and h.drag then
            state.drag = h
            h.drag(mx, false)
            if e.event == "press" then h.drag(mx, true); state.drag = nil end
        elseif h and h.action then
            h.action()
        elseif e.event == "press" then
            mp.command("no-osd cycle pause")
        else
            state.pressed_empty = true
        end
    elseif e.event == "up" then
        if state.drag then
            state.drag.drag(mx, true)
            state.drag = nil
        elseif state.pressed_empty then
            mp.command("no-osd cycle pause")
        end
        state.pressed_empty = false
    end
    render()
end, { complex = true })

mp.observe_property("mouse-pos", "native", function(_, p)
    if not p then return end
    local moved = p.x ~= state.mx or p.y ~= state.my
    state.mx, state.my, state.hover = p.x, p.y, p.hover
    if moved and p.hover then
        state.last_move = now()
        if opts.autohide > 0 then state.shown = true end
    end
    if state.drag and state.drag.drag then state.drag.drag(p.x, false) end
end)

mp.add_key_binding(nil, "toggle", function()
    state.shown = not state.shown
    state.last_move = now()
    if not state.shown then poke_corner() end
end)

mp.add_key_binding(nil, "escape", function()
    if mp.get_property_native("fullscreen") then
        mp.set_property_native("fullscreen", false)
    elseif state.shown then
        state.shown = false
    end
end)

mp.add_key_binding(nil, "save", function()
    local r = mp.command_native({ "screenshot", "video" })
    show_level({ message = r and "Saved the frame to Pictures" or "Couldn't save the frame" })
end)

mp.register_script_message("thumbfast-info", function(json)
    state.thumb = utils.parse_json(json)
end)

---------------------------------------------------------------------------
-- What shows when something changes

local seen = {}
local function on_level(name, value)
    if value == nil then return end
    if not seen[name] then seen[name] = true; return end
    if name == "speed" then
        local r = (value * 4 % 4 == 0) and string.format("%d×", value) or string.format("%.2f×", value)
        show_level({ value = r, label = "Speed" })
    else
        local muted = mp.get_property_native("mute")
        local vol = mp.get_property_number("volume", 100)
        show_level({ value = muted and "Muted" or string.format("%d%%", math.floor(vol + 0.5)), label = "Volume" })
    end
end
mp.observe_property("volume", "number", on_level)
mp.observe_property("mute", "bool", on_level)
mp.observe_property("speed", "number", on_level)
mp.observe_property("pause", "bool", function() poke_corner() end)
mp.register_event("seek", poke_corner)
mp.register_event("file-loaded", function()
    load_theme()
    poke_corner()
end)

load_theme()
mp.add_periodic_timer(1 / 30, render)
