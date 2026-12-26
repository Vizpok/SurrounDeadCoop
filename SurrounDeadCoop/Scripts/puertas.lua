-- Puertas con cerradura (BP_LockedDoor) y electricas: con teclado, con tarjeta y las del bunker.
--
-- El juego no manda nada de estas puertas por la red: se abrian solo en la PC de quien las
-- abria, y los demas chocaban con una puerta cerrada. El anfitrion guarda como esta cada una
-- y se lo cuenta a los invitados, tambien a los que llegan mas tarde. La puerta se reconoce
-- por donde esta, porque su nombre puede cambiar de una PC a otra.
local U = require("util")
local Correo = require("correo")
local Ganchos = require("ganchos")

local Puertas = {}
Puertas.CLASE = "/Game/Blueprints/Other/Doors/BP_LockedDoor.BP_LockedDoor_C"
-- Como mueve el juego cada puerta electrica: pieza y funcion.
local GIRO, VUELTA = { "Timeline_OpenDoor", "PlayFromStart" }, { "Timeline_CloseDoor", "PlayFromStart" }
local SUBIR, BAJAR = { "DoorTimeline", "Play" }, { "DoorTimeline", "Reverse" }
local OTRAS, BUNKER = "/Game/Blueprints/Other/Doors/", "/Game/Blueprints/Bunker/"
Puertas.ELECTRICAS = {
    teclado = { clase = OTRAS .. "Keypad/BP_KeypadDoor.BP_KeypadDoor_C", abrir = GIRO, cerrar = VUELTA },
    tarjeta = { clase = OTRAS .. "BP_KeycardDoor.BP_KeycardDoor_C", abrir = GIRO, cerrar = VUELTA },
    hangar = { clase = OTRAS .. "BP_HangarDoor.BP_HangarDoor_C", abrir = GIRO, cerrar = { "Timeline_OpenDoor", "Reverse" } },
    bunkerDoble = { clase = BUNKER .. "BP_DoubleBunkerDoor.BP_DoubleBunkerDoor_C", abrir = SUBIR, cerrar = BAJAR },
    bunkerEntrada = { clase = BUNKER .. "BP_LargeBunkerEntrance.BP_LargeBunkerEntrance_C", abrir = SUBIR, cerrar = BAJAR },
    bunkerGaraje = { clase = BUNKER .. "BP_BunkerGarageDoors.BP_BunkerGarageDoors_C", abrir = SUBIR, cerrar = BAJAR },
}
Puertas.REVISION_MS = 500

local VENTANA_TECLADO = "/Game/UI/Widgets/Other/KeypadUI.KeypadUI_C"

local ABRIR, CERRAR, POR_DETRAS = 1, 2, 3 -- por detras se abre al otro lado y se cierra sola
local ALCANCE = 500      -- cm entre el invitado y la puerta que dice haber tocado
local GIRO_S = 1.5       -- mientras gira, el juego aun no ha cambiado "Closed?"
local INTENTOS = 5
local ESPERA_ELECTRICA_S = 2 -- por si el aviso del propio juego aun esta en camino
local POR_REVISION = 4   -- puertas que se cuentan a cada invitado de una vez

-- Un grupo de cuatro mensajes: que hacer y X, Y, Z. El campo va en los dos bits de arriba.
local MENSAJE, CAMPO, MITAD = 15, 33554432, 16777216

local puertas    -- [clave] = la puerta de esta PC
local estado     -- [clave] = ABRIR o CERRAR, lo ultimo que se sabe
local pendientes -- [clave] = intentos que lleva sin quedar como dice "estado"
local tocadas    -- [clave] = cuando empezo a girar
local enviado    -- anfitrion: [mando] = { [clave] = lo que ya sabe ese invitado }
local electricas -- [clave] = { puerta, tipo } de esta PC
local distintas  -- [clave] = desde cuando esta al reves que en la PC del anfitrion
local aplicando, recibiendo, teclado, cuenta

function Puertas.reiniciar()
    puertas, estado, pendientes, tocadas, enviado, recibiendo = {}, {}, {}, {}, {}, {}
    electricas, distintas = {}, {}
    aplicando, teclado = false, nil
    cuenta = { propias = 0, recibidas = 0, teclados = 0 }
end
Puertas.reiniciar()

local function claveDe(x, y, z) return string.format("%.0f %.0f %.0f", x, y, z) end
local function sitioDe(clave)
    local x, y, z = clave:match("^(%-?%d+) (%-?%d+) (%-?%d+)$")
    return { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }
end
local function claveDeActor(p)
    local s = p:K2_GetActorLocation()
    return claveDe(math.floor(s.X + 0.5), math.floor(s.Y + 0.5), math.floor(s.Z + 0.5))
end

local function girar(clave, funcion)
    tocadas[clave] = U.reloj()
    aplicando = true
    U.intentar("girar puerta", function()
        local p = puertas[clave]
        p[funcion](p)
    end)
    aplicando = false
end

local function porDetras(clave)
    if U.existe(puertas[clave]) then girar(clave, "EventDoorBehind") end
end

-- Se insiste hasta que la puerta quede como toca: puede estar girando, o no haber cargado.
local function dejarComoToca()
    for clave, intentos in pairs(pendientes) do
        local p = puertas[clave]
        if U.existe(p) and U.reloj() - (tocadas[clave] or -1e9) >= GIRO_S then
            if p["Closed?"] == (estado[clave] == CERRAR) or intentos >= INTENTOS then
                pendientes[clave] = nil
            else
                pendientes[clave] = intentos + 1
                p["IsLocked?"] = false
                girar(clave, "Event_Door")
            end
        end
    end
end

function Puertas.alNacer(puerta, _, _, modo)
    local clave = claveDeActor(puerta)
    puertas[clave], tocadas[clave] = puerta, nil
    if modo == "anfitrion" then
        -- Solo nace al cargar el valle, quiza con otra partida guardada: empieza cerrada.
        pendientes[clave] = nil
        if estado[clave] then estado[clave] = CERRAR end
    elseif estado[clave] == ABRIR then
        pendientes[clave] = 0 -- recargada: el juego la trae cerrada
    end
end

-- Puertas electricas. El juego manda "cambia" en vez de "abre" o "cierra", o no manda nada:
-- quien se pierde un aviso, o llega despues, la ve al reves para siempre.
function Puertas.alNacerElectrica(tipo)
    return function(puerta)
        local clave = claveDeActor(puerta)
        electricas[clave], distintas[clave], pendientes[clave] = { puerta = puerta, tipo = tipo }, nil, nil
    end
end

-- Solo el movimiento: la funcion del juego cobra la tarjeta y da experiencia y logros.
local function igualarElectrica(clave, e)
    local abierta = estado[clave] == ABRIR
    if not estado[clave] or (e.puerta["Open?"] == true) == abierta then
        distintas[clave] = nil
        return
    end
    distintas[clave] = distintas[clave] or U.reloj()
    if U.reloj() - distintas[clave] < ESPERA_ELECTRICA_S then return end
    distintas[clave] = U.reloj()
    local como = Puertas.ELECTRICAS[e.tipo][abierta and "abrir" or "cerrar"]
    local pieza = e.puerta[como[1]]
    pieza[como[2]](pieza)
end

local function revisarElectricas(modo)
    for clave, e in pairs(electricas) do
        if not U.existe(e.puerta) then
            electricas[clave] = nil
        else
            U.intentar("igualar puerta electrica", function()
                if modo ~= "anfitrion" then return igualarElectrica(clave, e) end
                local como = e.puerta["Open?"] == true and ABRIR or CERRAR
                if como ~= (estado[clave] or CERRAR) then estado[clave] = como end
            end)
        end
    end
end

local function enviar(mando, clave, accion)
    local s = sitioDe(clave)
    local grupo = { { MENSAJE, accion } }
    for i, v in ipairs({ s.X, s.Y, s.Z }) do grupo[i + 1] = { MENSAJE, i * CAMPO + v + MITAD } end
    return Correo.enviar(mando, grupo)
end

local function repartir(invitados)
    for _, inv in ipairs(invitados) do
        local quien, van = inv.mando:GetFullName(), 0
        local sabe = enviado[quien] or {}
        enviado[quien] = sabe
        for clave, como in pairs(estado) do
            if van >= POR_REVISION then break end
            if (sabe[clave] or CERRAR) ~= como then
                if not enviar(inv.mando, clave, como) then break end
                sabe[clave] = como
                van = van + 1
            end
        end
    end
end

function Puertas.revisar(modo, invitados)
    dejarComoToca()
    revisarElectricas(modo)
    if modo == "anfitrion" then repartir(invitados) end
end

local function contarPorDetras(clave, salvo)
    for _, inv in ipairs(Puertas.invitados()) do
        if inv.mando:GetFullName() ~= salvo then enviar(inv.mando, clave, POR_DETRAS) end
    end
end

-- Alguien ha usado una puerta en esta PC. "Closed?" todavia dice como estaba antes.
local function alUsar(modo, puerta, detras)
    if aplicando then return end
    local clave = claveDeActor(puerta)
    local accion = detras and POR_DETRAS or puerta["Closed?"] and ABRIR or CERRAR
    puertas[clave], tocadas[clave], pendientes[clave] = puerta, U.reloj(), nil
    if not detras then estado[clave] = accion end
    cuenta.propias = cuenta.propias + 1
    if modo == "anfitrion" then
        if detras then contarPorDetras(clave) end
        return
    end
    local mando = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerController(puerta, 0)
    if U.valido(mando) then Correo.pedir(mando, "puerta", clave .. " " .. accion) end
end

local function alPedirPuerta(mando, texto)
    local clave, accion = texto:match("^(%-?%d+ %-?%d+ %-?%d+) ([123])$")
    local cuerpo = mando:K2_GetPawn()
    if not clave or not U.deInvitado(cuerpo) then return end
    if U.distancia(sitioDe(clave), cuerpo:K2_GetActorLocation()) > ALCANCE then return end
    accion = tonumber(accion)
    cuenta.recibidas = cuenta.recibidas + 1
    local quien = mando:GetFullName()
    if accion == POR_DETRAS then
        if U.reloj() - (tocadas[clave] or -1e9) < GIRO_S then return end
        porDetras(clave)
        contarPorDetras(clave, quien)
        return
    end
    estado[clave], pendientes[clave] = accion, 0
    enviado[quien] = enviado[quien] or {}
    enviado[quien][clave] = accion -- el ya la ve asi
    dejarComoToca()
end

local function alRecibir(valor)
    local campo = math.floor(valor / CAMPO)
    if campo == 0 then
        recibiendo = { accion = valor }
        return
    end
    recibiendo[campo] = valor % CAMPO - MITAD
    if campo < 3 then return end
    local r = recibiendo
    recibiendo = {}
    if not r.accion or not r[1] or not r[2] then return end
    local clave = claveDe(r[1], r[2], r[3])
    cuenta.recibidas = cuenta.recibidas + 1
    if r.accion == POR_DETRAS then return porDetras(clave) end
    estado[clave] = r.accion
    if electricas[clave] then return end
    pendientes[clave] = 0
    dejarComoToca()
end

-- Cuando un invitado usa un teclado, el juego abre la ventana en la PC del anfitrion y le
-- quita el control. Se cierra y se abre la puerta: el codigo es distinto en cada PC, asi que
-- el invitado no podria acertarlo.
local function tecladoDeInvitado(puerta, _, quien)
    local ventana = teclado
    teclado = nil
    if not U.deInvitado(quien:get()) or not U.valido(ventana) or not ventana:IsInViewport() then return end
    if not U.valido(ventana.DoorRef) or ventana.DoorRef:GetFullName() ~= puerta:GetFullName() then return end
    ventana:PausePressed()
    if puerta["Open?"] ~= true then puerta:MC_OpenDoor(quien:get()) end -- si no, la cerraria
    cuenta.teclados = cuenta.teclados + 1
end

function Puertas.enganchar(invitados)
    Puertas.invitados = invitados
    for _, modo in ipairs({ "invitado", "anfitrion" }) do
        Ganchos.poner(modo, Puertas.CLASE, "Event_Door", function(p) alUsar(modo, p, false) end)
        Ganchos.poner(modo, Puertas.CLASE, "EventDoorBehind", function(p) alUsar(modo, p, true) end)
    end
    Ganchos.poner("anfitrion", VENTANA_TECLADO, "Construct", function(ventana) teclado = ventana end)
    Ganchos.poner("anfitrion", Puertas.ELECTRICAS.teclado.clase, "OnServerExecuteInteract", tecladoDeInvitado)
    Correo.atender("puerta", alPedirPuerta)
    Correo.recibir({ [MENSAJE] = alRecibir })
end

function Puertas.resumen()
    local n, abiertas = 0, 0
    for _ in pairs(puertas) do n = n + 1 end
    for _, como in pairs(estado) do if como == ABRIR then abiertas = abiertas + 1 end end
    return string.format("puertas con cerradura: %d en esta PC, %d abiertas, %d usadas aqui, %d avisos recibidos, %d teclados",
        n, abiertas, cuenta.propias, cuenta.recibidas, cuenta.teclados)
end

return Puertas
