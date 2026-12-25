-- mtt_LiveTakeMarkerSubtitles.lua
-- Run once to follow top-folder take markers in the video window, again to stop.
-- The master Video processor is part of the project while active: stop before
-- saving or rendering if the subtitle overlay should not be included.

local function collect_events(proj)
  local candidates = {}
  local function add(time, kind, item, text)
    candidates[#candidates + 1] = { time = time, kind = kind, item = item, text = text, order = #candidates + 1 }
  end

  local depth = 0
  for i = 0, reaper.CountTracks(proj) - 1 do
    local track = reaper.GetTrack(proj, i)
    local change = reaper.GetMediaTrackInfo_Value(track, "I_FOLDERDEPTH")
    if depth == 0 and change == 1 then
      for j = 0, reaper.CountTrackMediaItems(track) - 1 do
        local item = reaper.GetTrackMediaItem(track, j)
        local take = reaper.GetActiveTake(item)
        if take then
          local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
          local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
          local offset = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
          local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
          if len > 0 and rate > 0 then
            local src_end = offset + len * rate
            local has_text = false
            for k = 0, reaper.GetNumTakeMarkers(take) - 1 do
              local src, name = reaper.GetTakeMarker(take, k)
              if src ~= -1 and src >= offset and type(name) == "string" and name ~= "" then
                if name == "B" and src <= src_end then
                  add(src == src_end and pos + len or pos + (src - offset) / rate, 2, item)
                elseif name ~= "B" and src < src_end then
                  add(pos + (src - offset) / rate, 3, item, name)
                  has_text = true
                end
              end
            end
            if has_text then add(pos + len, 1, item) end
          end
        end
      end
    end
    depth = depth + change
  end

  table.sort(candidates, function(a, b)
    if a.time ~= b.time then return a.time < b.time end
    if a.kind ~= b.kind then return a.kind < b.kind end
    return a.order < b.order
  end)

  -- At a shared time, cuts and B are processed before new text. A synthetic
  -- cut only clears its own subtitle, not one that has since replaced it.
  local events, owner, text = {}, nil, ""
  local i = 1
  while i <= #candidates do
    local time, previous = candidates[i].time, text
    repeat
      local event = candidates[i]
      if event.kind == 3 then
        owner, text = event.item, event.text
      elseif event.kind == 2 or event.item == owner then
        owner, text = nil, ""
      end
      i = i + 1
    until i > #candidates or candidates[i].time ~= time
    if text ~= previous then events[#events + 1] = { time = time, text = text } end
  end
  return events
end

local function literal(text)
  local paragraphs = {}
  for paragraph in text:gmatch("[^\r\n]+") do
    local line = paragraph:gsub('%c', ' '):gsub(' +', ' '):match('^%s*(.-)%s*$')
    if line ~= "" then
      paragraphs[#paragraphs + 1] = line:gsub('\\', '\\\\'):gsub('"', '\\"')
    end
  end
  return '"' .. table.concat(paragraphs, '\\n') .. '"'
end

local function header(guid)
  return "// MTT Live Take Marker Subtitles\n// mtt_LiveTakeMarkerSubtitles " .. guid .. "\n"
end

local function video_code(events, guid)
  local code = { header(guid), [[//@param1:size 'Text height' 0.0463 0.01 0.15 0.0463 0.0001
//@param2:ypos 'Vertical position' 0.92 0 1 0.5 0.01
// //@param3:opacity 'Background opacity' 0.65 0 1 0.5 0.01
//@param4:red 'Text red' 1 0 1 0.5 0.01
//@param5:green 'Text green' 1 0 1 0.5 0.01
//@param6:blue 'Text blue' 1 0 1 0.5 0.01
project_wh_valid === 0 ? input_info(0, project_w, project_h);
gfx_a2 = 0;
gfx_blit(0, 1);
]] }
  -- The video frame selects a state, including the empty state before marker 1.
  -- A balanced tree keeps seeks independent of playback history and script ticks.
  local function emit(first, last)
    if first == last then
      local text = first == 0 and "" or events[first].text
      code[#code + 1] = "caption = " .. literal(text) .. ";"
      return
    end
    local mid = (first + last + 1) // 2
    local time = string.format("%.12f", events[mid].time):gsub(",", ".")
    code[#code + 1] = "project_time < " .. time .. " ? ("
    emit(first, mid - 1)
    code[#code + 1] = ") : ("
    emit(mid, last)
    code[#code + 1] = ");"
  end
  emit(0, #events)
  code[#code + 1] = [[
len = strlen(caption);
len > 0 ? (
  font = "AvenirNext-DemiBold";
  px = size * project_h;
  gfx_setfont(px, font);
  wrap_width = project_w * 2800 / 3840;
  // Each row stores a byte offset and length. Only split at spaces or hard breaks.
  rows = 0;
  i = first = word = n = widest = 0;
  loop(len + 1,
    ch = i == len ? 10 : str_getchar(caption, i);
    ch == 32 || ch == 10 ? (
      strcpy_substr(#line, caption, first, i - first);
      w = gfx_str_measure(#line);
      w > wrap_width && word > first ? (
        rows[2*n] = first;
        rows[2*n+1] = word - 1 - first;
        n += 1;
        first = word;
        strcpy_substr(#line, caption, first, i - first);
        w = gfx_str_measure(#line);
      );
      w > widest ? widest = w;
      ch == 10 ? (
        rows[2*n] = first;
        rows[2*n+1] = i - first;
        n += 1;
        first = i + 1;
      );
      word = i + 1;
    );
    i += 1;
  );
  // A single unbreakable word can still exceed the limit.
  widest > wrap_width ? px *= wrap_width / widest;
  px * n > project_h * 0.7 ? px = project_h * 0.7 / n;
  gfx_setfont(px, font);
  gfx_str_measure("Ag", w, h);
  step = h * 1.1;
  y = (project_h - n * step - h * 0.4) * ypos + h * 0.2;
  i = 0;
  loop(n,
    strcpy_substr(#line, caption, rows[2*i], rows[2*i+1]);
    w = gfx_str_measure(#line);
    x = (project_w - w) * 0.5;
    // gfx_set(0, 0, 0, opacity);
    // gfx_fillrect(x - h * 0.22, y, w + h * 0.44, step);
    gfx_set(red, green, blue, 1);
    gfx_str_draw(#line, x, y + h * 0.05);
    y += step;
    i += 1;
  );
);
]]
  return table.concat(code, "\n")
end

local proj = reaper.EnumProjects(-1)
local guid, last_change

local function project_open()
  local i = 0
  while true do
    local p = reaper.EnumProjects(i)
    if not p then return false end
    if p == proj then return true end
    i = i + 1
  end
end

local function find_overlay(master)
  for fx = 0, reaper.TrackFX_GetCount(master) - 1 do
    local id = reaper.TrackFX_GetFXGUID(master, fx)
    if guid then
      if id == guid then return fx end
    elseif id and id ~= "" then
      -- A project saved while running can contain our processor. A copied FX
      -- has a different GUID and must not be adopted or deleted.
      local ok, source = reaper.TrackFX_GetNamedConfigParm(master, fx, "VIDEO_CODE")
      if ok and source:gsub("\r\n", "\n"):find(header(id), 1, true) == 1 then
        guid = id
        return fx
      end
    end
  end
end

reaper.atexit(function()
  reaper.set_action_options(8)
  if not guid or not project_open() then return end
  local master = reaper.GetMasterTrack(proj)
  local fx = find_overlay(master)
  if fx then reaper.TrackFX_Delete(master, fx) end
end)

local function update()
  if reaper.EnumProjects(-1) ~= proj then
    if project_open() then reaper.defer(update) end
    return
  end
  local change = reaper.GetProjectStateChangeCount(proj)
  if change ~= last_change then
    local master = reaper.GetMasterTrack(proj)
    local fx = find_overlay(master)
    if guid and not fx then return end  -- The user removed the processor.
    local events = collect_events(proj)
    if not fx and #events > 0 then
      fx = reaper.TrackFX_AddByName(master, "Video processor", false, -1)
      if fx < 0 then error("Could not add the REAPER Video processor to the master.") end
      guid = reaper.TrackFX_GetFXGUID(master, fx)
      if not guid or guid == "" then
        guid = nil
        reaper.TrackFX_Delete(master, fx)
        error("Could not identify the new subtitle processor.")
      end
    end
    if fx then
      local source = video_code(events, guid)
      local ok, current = reaper.TrackFX_GetNamedConfigParm(master, fx, "VIDEO_CODE")
      if not ok or current:gsub("\r\n", "\n") ~= source then
        if not reaper.TrackFX_SetNamedConfigParm(master, fx, "VIDEO_CODE", source) then
          error("Could not update the subtitle Video processor.")
        end
      end
    end
    last_change = reaper.GetProjectStateChangeCount(proj)
  end
  reaper.defer(update)
end

reaper.set_action_options(1 | 4)
update()
