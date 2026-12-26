-- Como le va el juego a cada invitado: imagenes por segundo de su PC, si avanza mas despacio de
-- lo que deberia y que version del mod tiene. Lo cuenta el, y el anfitrion lo apunta en UE4SS.log
-- y avisa si las versiones no coinciden, que es una causa habitual de tirones.
local U = require("util")
local Correo = require("correo")

local Estado = {}
Estado.VERSION = "1.3.0" -- la misma que version.txt
Estado.REVISION_MS = 250

local ENVIO_MS = 10000
local ANOTAR_MS = 60000
local SIN_DATOS_MS = 45000
local ANDANDO, PASO_MINIMO = 1, 100

local tiempo, muestras        -- invitado: suma de lo que dura cada imagen, y cuantas
local pedida, avanzada        -- invitado: velocidad que deberia llevar y la que lleva
local faltaMs
local datos                   -- anfitrion: [nombre del mando] = { jugador, fps, ritmo, version, ms, avisado }

local function vaciar() tiempo, muestras, pedida, avanzada = 0, 0, 0, 0 end

function Estado.reiniciar()
    vaciar()
    faltaMs, datos = ENVIO_MS, {}
end
Estado.reiniciar()

-- Invitado --------------------------------------------------------------------------------

local function medir(mando, cuerpo)
    local s = U.buscar("/Script/Engine.Default__GameplayStatics"):GetWorldDeltaSeconds(mando)
    if s > 0 then tiempo, muestras = tiempo + s, muestras + 1 end
    local m = cuerpo.CharacterMovement
    if m.MovementMode == ANDANDO and cuerpo.bIsCrouched ~= true then
        local v = math.sqrt(m.Velocity.X ^ 2 + m.Velocity.Y ^ 2)
        if v > PASO_MINIMO then pedida, avanzada = pedida + m.MaxWalkSpeed, avanzada + v end
    end
    faltaMs = faltaMs - Estado.REVISION_MS
    if faltaMs > 0 or muestras == 0 then return end
    local ritmo = pedida > 0 and 100 * avanzada / pedida or 100
    Correo.pedir(mando, "estado", string.format("%.0f %.0f %s", muestras / tiempo, ritmo, Estado.VERSION))
    vaciar()
    faltaMs = ENVIO_MS
end

-- Anfitrion ------------------------------------------------------------------------------

local function nombreDe(mando)
    local nombre = "un invitado"
    U.intentar("leer el nombre del invitado", function() nombre = mando.PlayerState:GetPlayerName():ToString() end)
    return nombre
end

local function ficha(mando)
    local clave = mando:GetFullName()
    datos[clave] = datos[clave] or { mando = mando, jugador = nombreDe(mando), callado = 0, anotar = 0 }
    return datos[clave]
end

local function alRecibir(mando, texto)
    local fps, ritmo, version = texto:match("^(%d+) (%d+) (%d[%d%.]*)$")
    if not fps or #texto > 40 then return end
    local d = ficha(mando)
    d.fps, d.ritmo, d.version, d.callado = tonumber(fps), tonumber(ritmo), version, 0
    if version ~= Estado.VERSION and not d.avisado then
        d.avisado = true
        U.aviso("%s tiene la versión %s del mod y tú la %s: actualizad los dos o irá a tirones.", d.jugador, version, Estado.VERSION)
    end
end

local function texto(d)
    if not d.fps then return d.jugador .. ": sin datos" end
    return string.format("%s: %d fps, avanza al %d %% de su velocidad, versión %s", d.jugador, d.fps, d.ritmo, d.version)
end

local function vigilar(invitados)
    for clave, d in pairs(datos) do
        if not U.existe(d.mando) then datos[clave] = nil end
    end
    for _, g in ipairs(invitados) do
        local d = ficha(g.mando)
        d.callado, d.anotar = d.callado + Estado.REVISION_MS, d.anotar + Estado.REVISION_MS
        if not d.fps and not d.avisado and d.callado >= SIN_DATOS_MS then
            d.avisado = true
            U.aviso("No llegan datos de %s: comprobad que tenéis la misma versión del mod (%s).", d.jugador, Estado.VERSION)
        end
        if d.fps and d.anotar >= ANOTAR_MS then
            d.anotar = 0
            U.log("Invitado %s", texto(d))
        end
    end
end

function Estado.enganchar() Correo.atender("estado", alRecibir) end

function Estado.revisar(modo, invitados, conCuerpoPropio)
    if modo == "anfitrion" then vigilar(invitados)
    elseif modo == "invitado" then conCuerpoPropio(medir) end
end

function Estado.resumen()
    local lista = {}
    for _, d in pairs(datos) do lista[#lista + 1] = texto(d) end
    return "estado: versión " .. Estado.VERSION .. "; invitados: " .. (#lista > 0 and table.concat(lista, "; ") or "ninguno")
end

return Estado
