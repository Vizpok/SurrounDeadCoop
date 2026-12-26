-- Que los jugadores se muevan sin saltos, tambien con mala conexion.
--
-- El anfitrion calcula el paso de cada invitado con la velocidad que cree que lleva y luego
-- lo coloca donde dice el invitado, de golpe. Si las dos velocidades son iguales, el sitio
-- coincide y Unreal suaviza el resto. El juego manda la velocidad con mensajes que se pueden
-- perder; aqui cada invitado cuenta la suya, y el anfitrion la usa solo para ese personaje.
--
-- Ademas el juego devuelve al invitado cada cambio de velocidad que el mismo hizo. Con 100 ms
-- de ping, ese eco llega cuando ya va a otra cosa y le cambia el paso: hay que descartarlo.
local U = require("util")
local Correo = require("correo")

local Movimiento = {}
Movimiento.REVISION_MS = 50
Movimiento.CLASE = "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C"

local VELOCIDAD_MAXIMA = 1500 -- el juego llega a 750; lo que pase de aqui no es creible
local VELOCIDAD_CORRER = 500  -- andar es 400 como mucho; correr, 650 o mas

-- Unreal trae 0,04 (anfitrion) y 0,1 (invitado). Con 100 ms de ping los avisos llegan a
-- rachas: mas tiempo = mas suave, y el companero se ve un poco mas atras de donde esta.
local SUAVIZADO_ANFITRION_S, SUAVIZADO_INVITADO_S = 0.2, 0.15
-- Un hueco de la conexion mayor que esto se ve como un salto (centimetros; trae 256 y 384).
local HUECO_SUAVE, HUECO_MAXIMO = 600, 900

local dicho   -- invitado: lo ultimo que conto
local mia     -- invitado: { nombre, actual, recientes = { [velocidad] = true }, espera }
local pedidas -- anfitrion: [nombre del mando] = { mando, andar, agachado }
local ecos
local enganchado = false

function Movimiento.reiniciar() dicho, mia, pedidas, ecos = nil, nil, {}, 0 end
Movimiento.reiniciar()

-- Invitado --------------------------------------------------------------------

local function contar(mando, cuerpo)
    local m = cuerpo.CharacterMovement
    local texto = string.format("%.2f %.2f", m.MaxWalkSpeed, m.MaxWalkSpeedCrouched)
    local clave = cuerpo:GetFullName() .. texto
    if clave == dicho then return end
    Correo.pedir(mando, "velocidad", texto)
    dicho = clave
end

-- Lo que puede tardar en volver un eco: ir, volver y algo de margen.
local function esperaDelEco(mando)
    local ms = 100
    U.intentar("leer el ping propio", function() ms = mando.PlayerState:GetPingInMilliseconds() end)
    return math.min(1000, 200 + 2 * ms)
end

local function redondo(v) return math.floor(v + 0.5) end

-- El invitado acaba de echar a correr o de parar: manda el.
local function alDecidir(cuerpo, velocidad)
    local mando, nombre = cuerpo.Controller, cuerpo:GetFullName()
    if not mia or mia.nombre ~= nombre or mia.espera <= 0 then mia = { nombre = nombre, recientes = {} } end
    mia.actual, mia.recientes[redondo(velocidad)] = velocidad, true
    mia.espera = esperaDelEco(mando)
    contar(mando, cuerpo) -- ya, sin esperar a la proxima revision
end

-- Llega una velocidad del anfitrion. Puede ser el eco de algo que ya paso, o una orden nueva:
-- apuntar, cambiar de arma o quedarse sin resistencia.
local function alRecibir(cuerpo, velocidad)
    if not mia or mia.espera <= 0 or mia.nombre ~= cuerpo:GetFullName() then return end
    if redondo(velocidad) == redondo(mia.actual) then return end
    local eco = velocidad >= VELOCIDAD_CORRER or mia.recientes[redondo(velocidad)]
    if eco and (velocidad >= VELOCIDAD_CORRER or cuerpo.StaminaComponent.CurrentStamina > 0.5) then
        cuerpo.CharacterMovement.MaxWalkSpeed = mia.actual
        ecos = ecos + 1
    else
        mia = nil
    end
end

-- Anfitrion -------------------------------------------------------------------

local function creible(v) return v ~= nil and v > 0 and v <= VELOCIDAD_MAXIMA end

function Movimiento.engancharMensajes()
    Correo.atender("velocidad", function(mando, texto)
        local andar, agachado = texto:match("^([%d%.]+) ([%d%.]+)$")
        andar, agachado = tonumber(andar), tonumber(agachado)
        if not creible(andar) or not creible(agachado) then return end
        pedidas[mando:GetFullName()] = { mando = mando, andar = andar, agachado = agachado }
    end)
end

-- Solo el valor: la funcion del juego se lo reenviaria al invitado y le pisaria el suyo.
local function aplicar(p, cuerpo)
    local m = cuerpo.CharacterMovement
    if math.abs(m.MaxWalkSpeed - p.andar) > 0.5 then m.MaxWalkSpeed = p.andar end
    if math.abs(m.MaxWalkSpeedCrouched - p.agachado) > 0.5 then m.MaxWalkSpeedCrouched = p.agachado end
end

local function aplicarTodas(esJugador)
    for nombre, p in pairs(pedidas) do
        if not U.existe(p.mando) then
            pedidas[nombre] = nil
        else
            local cuerpo = p.mando:K2_GetPawn()
            if esJugador(cuerpo) then aplicar(p, cuerpo) end
        end
    end
end

-- Las dos ---------------------------------------------------------------------

function Movimiento.revisar(modo, mando, cuerpo, esJugador)
    if modo == "anfitrion" then
        aplicarTodas(esJugador)
    elseif modo == "invitado" and mando and esJugador(cuerpo) then
        if mia then mia.espera = mia.espera - Movimiento.REVISION_MS end
        contar(mando, cuerpo)
    end
end

-- Cuando ya hay un personaje: antes la clase no esta cargada.
function Movimiento.enganchar()
    if enganchado then return end
    enganchado = true
    U.intentar("enganchar velocidad", function()
        RegisterHook(Movimiento.CLASE .. ":UpdatePlayerSpeed", function(contexto, velocidad)
            U.intentar("velocidad propia", function()
                local cuerpo = contexto:get()
                if U.modo(cuerpo) == "invitado" and cuerpo:IsLocallyControlled() then alDecidir(cuerpo, velocidad:get()) end
            end)
        end)
        RegisterHook(Movimiento.CLASE .. ":MC_UpdateSpeed", function(contexto, velocidad)
            U.intentar("velocidad recibida", function()
                local cuerpo = contexto:get()
                local modo = U.modo(cuerpo)
                if modo == "invitado" and cuerpo:IsLocallyControlled() then
                    alRecibir(cuerpo, velocidad:get())
                elseif modo == "anfitrion" and U.valido(cuerpo.Controller) then
                    -- El invitado tardara un ping en enterarse: hasta que lo diga, sigue igual.
                    local p = pedidas[cuerpo.Controller:GetFullName()]
                    if p then aplicar(p, cuerpo) end
                end
            end)
        end)
    end)
end

-- Antes de que se mueva por primera vez: Unreal copia estos valores al empezar.
function Movimiento.suavizar(cuerpo)
    U.intentar("suavizar movimiento", function()
        local m = cuerpo.CharacterMovement
        m.ListenServerNetworkSimulatedSmoothLocationTime = SUAVIZADO_ANFITRION_S
        m.ListenServerNetworkSimulatedSmoothRotationTime = SUAVIZADO_ANFITRION_S
        m.NetworkSimulatedSmoothLocationTime = SUAVIZADO_INVITADO_S
        m.NetworkMaxSmoothUpdateDistance = HUECO_SUAVE
        m.NetworkNoSmoothUpdateDistance = HUECO_MAXIMO
    end)
end

-- El inventario y la pantalla de muerte ponen camara lenta. En la PC del anfitrion frena a
-- todos; en la de un invitado lo descuadra. Con el minimo y el maximo en 1 no puede cambiar.
function Movimiento.tiempoNormal(actor)
    U.intentar("tiempo normal", function()
        local mundo = actor:GetWorld().PersistentLevel.WorldSettings
        if mundo.MinGlobalTimeDilation ~= 1 or mundo.MaxGlobalTimeDilation ~= 1 then
            mundo.MinGlobalTimeDilation, mundo.MaxGlobalTimeDilation = 1, 1
        end
        if mundo.TimeDilation ~= 1 then mundo.TimeDilation = 1 end
    end)
end

function Movimiento.resumen()
    local lista = {}
    for _, p in pairs(pedidas) do lista[#lista + 1] = string.format("%.0f/%.0f", p.andar, p.agachado) end
    return "movimiento: velocidades recibidas " .. (#lista > 0 and table.concat(lista, ", ") or "ninguna")
        .. "; " .. ecos .. " ecos descartados (invitado)"
end

return Movimiento
