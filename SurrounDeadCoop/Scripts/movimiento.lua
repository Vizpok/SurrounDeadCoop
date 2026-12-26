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
local Ganchos = require("ganchos")

local Movimiento = {}
Movimiento.REVISION_MS = 50
Movimiento.CLASE = U.PERSONAJE

local VELOCIDAD_MAXIMA = 1500 -- el juego llega a 750; lo que pase de aqui no es creible
local VELOCIDAD_CORRER = 500  -- andar es 400 como mucho; correr, 650 o mas

-- Unreal trae 0,04 (anfitrion) y 0,1 (invitado). Con 100 ms de ping los avisos llegan a
-- rachas: mas tiempo = mas suave, y el companero se ve un poco mas atras de donde esta.
local SUAVIZADO_ANFITRION_S, SUAVIZADO_INVITADO_S, SUAVIZADO_GIRO_S = 0.2, 0.15, 0.1
-- Un hueco de la conexion mayor que esto se ve como un salto (centimetros; trae 256 y 384).
local HUECO_SUAVE, HUECO_MAXIMO = 600, 900

-- Medidas del cuerpo que usa el juego: de pie y al saltar una valla o trepar.
local ANCHO, ALTO, ANCHO_TREPANDO, ALTO_TREPANDO = 30, 82, 15, 30
local TREPAR_MAXIMO_MS = 3500 -- si dura mas, se perdio el aviso de que ya habia terminado

local dicho   -- invitado: lo ultimo que conto
local mia     -- invitado: { nombre, actual, recientes = { [velocidad] = true }, espera }
local pedidas -- anfitrion: [nombre del mando] = { mando, andar, agachado }
local ecos
local encogidoMs -- invitado: cuanto lleva trepando; nil si no
local enganchado = false

function Movimiento.reiniciar() dicho, mia, encogidoMs, pedidas, ecos = nil, nil, nil, {}, 0 end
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

-- Al cambiar de arma mientras corre, el juego espera a que el anfitrion le devuelva la
-- velocidad y mientras tanto lo frena: un ida y vuelta entero a paso lento.
local function alCambiarDeArma(cuerpo)
    if not cuerpo:IsLocallyControlled() or cuerpo["Sprinting?"] ~= true then return end
    if cuerpo["IsADS?"] == true or cuerpo["SprintingRestricted?"] == true then return end
    local armado = cuerpo["HoldingFirearm?"] == true or cuerpo["HoldingMelee?"] == true
    local velocidad = armado and 650 or 750
    cuerpo.CharacterMovement.MaxWalkSpeed = velocidad
    alDecidir(cuerpo, velocidad)
    mia.recientes[350], mia.recientes[400] = true, true
end

-- El cansancio lo calcula el anfitrion y al invitado solo le llega el dibujo de la barra: su PC
-- creia que nunca se cansaba y echaba a correr para que el anfitrion lo frenara.
local function alCansarse(cuerpo, resistencia)
    if not cuerpo:IsLocallyControlled() then return end
    local v = resistencia:get()
    if v < 0.5 then
        -- Con 0 exacto el juego no deja de correr agachado ni de nadar deprisa.
        local aprisa = cuerpo["CrouchSprinting?"] == true or cuerpo.SwimmingComponent["FastSwimming?"] == true
        v = aprisa and 0.5 or 0
    end
    cuerpo.StaminaComponent.CurrentStamina = v
end

-- Al rodar o golpear, el juego gira el cuerpo solo en la PC del anfitrion.
local function alRodar(cuerpo)
    if not cuerpo:IsLocallyControlled() then return end
    local v = cuerpo:GetLastMovementInputVector()
    if v.X == 0 and v.Y == 0 then return end
    cuerpo:K2_SetActorRotation({ Pitch = 0, Yaw = math.deg(math.atan(v.Y, v.X)), Roll = 0 }, false)
end

-- El juego encoge el cuerpo para pasar la valla solo donde manda: en la PC del invitado seguia
-- entero, chocaba con ella y el anfitrion lo arrastraba.
local function alCambiarDeMedida(cuerpo, _, alto)
    if not U.esMio(cuerpo) then return end
    local encoge = alto:get() < ALTO
    encogidoMs = encoge and 0 or nil
    cuerpo.CapsuleComponent:SetCapsuleSize(encoge and ANCHO_TREPANDO or ANCHO, encoge and ALTO_TREPANDO or ALTO, true)
end

local function revisarMedida(cuerpo)
    if not encogidoMs then return end
    encogidoMs = encogidoMs + Movimiento.REVISION_MS
    if encogidoMs < TREPAR_MAXIMO_MS or cuerpo["ClimbingLadder?"] == true then return end
    encogidoMs = nil
    cuerpo.CapsuleComponent:SetCapsuleSize(ANCHO, ALTO, true)
end

-- Anfitrion -------------------------------------------------------------------

local function creible(v) return v ~= nil and v > 0 and v <= VELOCIDAD_MAXIMA end

-- Solo el valor: la funcion del juego se lo reenviaria al invitado y le pisaria el suyo.
local function aplicar(p, cuerpo)
    local m = cuerpo.CharacterMovement
    if math.abs(m.MaxWalkSpeed - p.andar) > 0.5 then m.MaxWalkSpeed = p.andar end
    if math.abs(m.MaxWalkSpeedCrouched - p.agachado) > 0.5 then m.MaxWalkSpeedCrouched = p.agachado end
end

function Movimiento.engancharMensajes()
    Ganchos.poner("invitado", U.PERSONAJE, "MC_UpdateWeaponSpeed", alCambiarDeArma)
    Ganchos.poner("invitado", U.PERSONAJE, "Client_UpdateStaminaUI", alCansarse)
    Ganchos.poner("invitado", U.PERSONAJE, "Client_RollRotation", alRodar)
    Ganchos.poner("invitado", U.PERSONAJE, "MC_SetCapsuleSize", alCambiarDeMedida)
    Correo.atender("velocidad", function(mando, texto)
        local andar, agachado = texto:match("^([%d%.]+) ([%d%.]+)$")
        andar, agachado = tonumber(andar), tonumber(agachado)
        if not creible(andar) or not creible(agachado) then return end
        local p = { mando = mando, andar = andar, agachado = agachado }
        pedidas[mando:GetFullName()] = p
        local cuerpo = mando:K2_GetPawn()
        if U.esPersonaje(cuerpo) then aplicar(p, cuerpo) end -- ya: 50 ms a otro paso se notan
    end)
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
        revisarMedida(cuerpo)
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

-- Lo mismo en el molde de la clase, que es de donde salen los siguientes: a uno que ya ha nacido
-- llega tarde, porque Unreal copia los valores antes de que el mod pueda verlo.
function Movimiento.suavizarClase(clase)
    if not clase then return end
    U.intentar("suavizar clase", function()
        local m = clase:GetCDO().CharacterMovement
        if m.NetworkMaxSmoothUpdateDistance == HUECO_SUAVE then return end
        U.detalle("Suavizado de serie: %.2f s, giro %.2f s, huecos %.0f y %.0f cm", m.NetworkSimulatedSmoothLocationTime,
            m.NetworkSimulatedSmoothRotationTime, m.NetworkMaxSmoothUpdateDistance, m.NetworkNoSmoothUpdateDistance)
        m.NetworkSimulatedSmoothLocationTime = SUAVIZADO_INVITADO_S
        m.NetworkSimulatedSmoothRotationTime = SUAVIZADO_GIRO_S
        m.NetworkMaxSmoothUpdateDistance = HUECO_SUAVE
        m.NetworkNoSmoothUpdateDistance = HUECO_MAXIMO
        if m.NetworkMaxSmoothUpdateDistance ~= HUECO_SUAVE then error("el juego no acepto el cambio") end
        U.log("Movimiento suavizado en %s", clase:GetFullName():match("[^.]+$"))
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
