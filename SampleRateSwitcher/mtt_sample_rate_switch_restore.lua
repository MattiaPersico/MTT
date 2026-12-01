local major_version = 0
local minor_version = 3

-- File condiviso con mtt_sample_rate_switch_rec: contiene il sample rate da
-- ripristinare.
local TEMP_FILE = reaper.GetResourcePath() .. "/.mtt_sample_rate_switch.txt"

local proj = 0

-- Legge il file temporaneo per recuperare il sample rate salvato.
local file = io.open(TEMP_FILE, "r")
if file then
  -- Legge tutto il contenuto del file.
  local content = file:read("*a")
  -- Chiude il file dopo la lettura.
  file:close()
  -- Estrae sample rate e flag "usa il rate del progetto" ("<rate> <use>").
  -- Un file scritto dalla 0.2 contiene solo il rate: il flag resta com'e'.
  local rate_s, use_s = content:match("(%d+)%s*(%d*)")
  local rate, use = tonumber(rate_s), tonumber(use_s)
  if rate then
    -- Rimette il flag salvato: con USE=0 il progetto torna a seguire il rate
    -- globale, che e' quello che il dispositivo deve riprendere.
    if use then
      reaper.GetSetProjectInfo(proj, "PROJECT_SRATE_USE", use, true)
    end
    reaper.GetSetProjectInfo(proj, "PROJECT_SRATE", rate, true)
    -- Ottiene il sample rate corrente del dispositivo audio.
    local _retval, current = reaper.GetAudioDeviceInfo('SRATE')
    -- Riavvia il motore audio se il dispositivo e' su un altro rate, o se il
    -- progetto torna al rate globale (USE=0: il rate salvato non conta piu').
    if rate ~= tonumber(current) or (use and use ~= 1) then
      reaper.Audio_Quit()
      reaper.Audio_Init()
    end
  end
end
