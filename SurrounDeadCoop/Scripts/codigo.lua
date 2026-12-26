-- El codigo de cada jugador es su SteamID64: con el se conecta el otro.
local Codigo = {}

local BASE, RESTO = "76561", 197960265728 -- 76561197960265728 + numero de cuenta
local CARPETA = (debug.getinfo(1, "S").source:match("^@?(.*)[/\\]Scripts[/\\]") or ".")
local ULTIMO = CARPETA .. "/ultimo_codigo.txt"

local function leer(ruta)
    local f = io.open(ruta, "r")
    if not f then return nil end
    local t = f:read("*a")
    f:close()
    return t
end

-- Steam deja el numero de cuenta junto a las partidas guardadas. nil si no esta.
function Codigo.propio()
    local datos = os.getenv("LOCALAPPDATA")
    local t = datos and leer(datos .. "/SurrounDead/Saved/SaveGames/steam_autocloud.vdf")
    local cuenta = t and tonumber(t:match('"accountid"%s*"(%d+)"'))
    if not cuenta or cuenta == 0 then return nil end
    return BASE .. string.format("%012.0f", RESTO + cuenta)
end

-- El ultimo codigo al que se conecto este jugador, para no escribirlo otra vez.
function Codigo.ultimo()
    local t = leer(ULTIMO)
    return t and t:match("^[%d%.:]+") or ""
end

function Codigo.recordar(codigo)
    local f = io.open(ULTIMO, "w")
    if not f then return end
    f:write(codigo)
    f:close()
end

return Codigo
