-- Como le va el juego a cada invitado: imagenes por segundo de su PC, si avanza mas despacio de
-- lo que deberia y que version del mod tiene. Lo cuenta el, y el anfitrion lo apunta en UE4SS.log
-- y avisa si las versiones no coinciden, que es una causa habitual de tirones.
--
-- Ademas, diez segundos de cada minuto mira imagen a imagen cuanto se ha movido de verdad: la
-- velocidad del juego no se entera de que algo lo ha devuelto atras.
local U = require("util")
local Correo = require("correo")

local Estado = {}
Estado.VERSION = "1.4.0" -- la misma que version.txt
Estado.REVISION_MS = 250
Estado.CADA_IMAGEN_MS = 1 -- UE4SS mira sus relojes una vez por imagen

local ENVIO_MS = 10000
local ANOTAR_MS = 60000
local SIN_DATOS_MS = 45000
local ANDANDO, PASO_MINIMO = 1, 100
local MIRAR_S, CADA_S = 10, 60
local ATRAS = 5 -- cm en contra de su marcha: algo lo ha recolocado

local tiempo, muestras        -- invitado: suma de lo que dura cada imagen, y cuantas
local pedida, avanzada        -- invitado: velocidad que deberia llevar y la que lleva
local faltaMs
local paso                    -- invitado: lo que va midiendo: { desde, peor, camino, debido, saltos, cuerpo, x, y }
local datos                   -- anfitrion: [nombre del mando] = { jugador, fps, ritmo, version, ms, avisado }

local function vaciar() tiempo, muestras, pedida, avanzada = 0, 0, 0, 0 end

function Estado.reiniciar()
    vaciar()
    faltaMs, datos, paso = ENVIO_MS, {}, nil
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

-- Una vez por imagen.
local function medirPaso(mando, cuerpo)
    local ahora = U.reloj()
    if not paso or ahora - paso.desde >= CADA_S then paso = { desde = ahora, peor = 0, camino = 0, debido = 0, saltos = 0 } end
    if paso.enviado then return end
    if ahora - paso.desde >= MIRAR_S then
        paso.enviado = true
        if paso.debido < 10 * PASO_MINIMO then return end -- casi no ha andado: no dice nada
        return Correo.pedir(mando, "marcha", string.format("%.0f %.0f %.0f", 1000 * paso.peor,
            math.max(0, 100 * paso.camino / paso.debido), paso.saltos))
    end
    local s = U.buscar("/Script/Engine.Default__GameplayStatics"):GetWorldDeltaSeconds(mando)
    paso.peor = math.max(paso.peor, s)
    local m, sitio, nombre = cuerpo.CharacterMovement, cuerpo:K2_GetActorLocation(), cuerpo:GetFullName()
    local x, y = sitio.X, sitio.Y
    local vx, vy = m.Velocity.X, m.Velocity.Y
    local v = math.sqrt(vx * vx + vy * vy)
    if m.MovementMode == ANDANDO and v > PASO_MINIMO then
        if paso.cuerpo == nombre then
            local avance = ((x - paso.x) * vx + (y - paso.y) * vy) / v
            paso.camino, paso.debido = paso.camino + avance, paso.debido + v * s
            if avance < -ATRAS then paso.saltos = paso.saltos + 1 end
        end
        paso.cuerpo, paso.x, paso.y = nombre, x, y
    else
        paso.cuerpo = nil
    end
end

function Estado.cadaImagen(modo, mando, cuerpo)
    if modo == "invitado" and mando and cuerpo then medirPaso(mando, cuerpo) end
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

local function alRecibirMarcha(mando, texto)
    local peor, avance, saltos = texto:match("^(%d+) (%d+) (%d+)$")
    if not peor or #texto > 40 then return end
    ficha(mando).marcha = string.format("; en 10 s andando: avance real %s %%, %s saltos atrás, peor imagen %s ms", avance, saltos, peor)
end

local function texto(d)
    if not d.fps then return d.jugador .. ": sin datos" end
    return string.format("%s: %d fps, avanza al %d %% de su velocidad, versión %s%s", d.jugador, d.fps, d.ritmo, d.version, d.marcha or "")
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

function Estado.enganchar()
    Correo.atender("estado", alRecibir)
    Correo.atender("marcha", alRecibirMarcha)
end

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
