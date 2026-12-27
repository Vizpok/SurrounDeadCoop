-- Crear partida (anfitrion) y unirse (invitado).
--
-- El juego no cambia nunca de mapa: vive en PersistentLevel y va cargando dentro el
-- menu o el valle. Por eso crear partida es reabrir PersistentLevel "escuchando".
-- El juego solo sabe dar personaje al jugador 0 (el anfitrion). Aqui se le da uno al
-- invitado, se le devuelve el suyo al anfitrion cuando el juego los confunde, y se
-- evita que cada PC mezcle sus partidas guardadas con las de la otra.
local U = require("util")
local Config = require("config")
local Progreso = require("progreso")
local Movimiento = require("movimiento")
local Ganchos = require("ganchos")
local Correo = require("correo")
local Codigo = require("codigo")
local Archivo = require("archivo")
local Mochilas = require("mochilas")
local MiProgreso = require("miprogreso")

local Conexion = {}

Conexion.CLASES = {
    nivel   = "/Game/Levels/PersistentLevel.PersistentLevel_C",
    valle   = "/Game/Levels/LongdownValley.LongdownValley_C",
    mando   = "/Game/Blueprints/BP_PlayerController.BP_PlayerController_C",
    jugador = U.PERSONAJE,
}
Conexion.REVISION_MS = 500

local MAPA, VALLE = "/Game/Levels/PersistentLevel", "LongdownValley"
local RANURA_INVITADO = "CoopInvitado"
local CONTROLADOR = "/Script/SteamSockets.SteamSocketsNetDriver"
local LIMITE_SIN_AVISO_MS = 90000 -- si no llega el aviso de "valle cargado"
local VIDA_SUELTO_MS = 3000
local LIMITE_CONECTAR_MS = 75000 -- el juego se rinde antes; esto es por si no avisa
local NO_SI_CHOCA, ESCALA = 3, 1 -- ajustar el sitio y, si no cabe, no crearlo; escala normal
local SIN_CUERPO_MS = 3000 -- lo que se espera antes de dar otro a quien se ha quedado sin el
local REPETIR_REAPARECER_MS = 8000
local VELOCIDAD = 200000 -- bytes por segundo y jugador; el juego trae la mitad
local VECES_POR_SEGUNDO = 1000 -- tope de envios; los de verdad los marca la velocidad del juego
local ESPERA_MAPA_MS = 2000
local ESCONDIDO = 1 -- ESlateVisibility::Collapsed
local HIERBA = "Character.GrassInteract"
local ESPERAR_CLAVE_MS = 5000 -- lo que se espera a que un invitado diga quien es
local LIMPIEZAS = 10 -- revisiones tras un cruce: la interfaz sobrante tarda en salir

local pendiente, mapaCargado, fuiInvitado = nil, false, false -- pendiente: "crear", "unirse" o "salir"
local conectandoMs, enMenu = 0, 0
local menuVisto, rondas = nil, 0
local hierbaPropia = false -- invitado: tenia puesto el efecto de la hierba, para devolverselo
local ajustesPropios -- los de su partida individual, para devolverlos al volver
local mandos, sueltos, cuerpoPropio, miCuerpo
local hooksDeReaparecer = false
local limpiezas = 0
local muerto        -- nil, "elegir" o "reapareciendo": lo que le toca ver a ESTE jugador
local esperaMs = 0
local ratonPropio = false -- anfitrion: si tenia el raton a la vista en la ultima revision
local valleListo, cuerpoListo = false, false -- invitado: el juego ya no va a poner a cero su progreso
local callado = 0 -- invitado: hace cuanto que ha dicho quien es
local miradas, vueltas, ratonAntes = 0, 0, false -- cuando buscar la pantalla de muerte del juego
Conexion.pantallaDeMuerte = false -- true si hay quien dibuje una propia

function Conexion.reiniciar()
    mandos = {}        -- anfitrion: [nombre] = { mando, invitado, valle, cuerpo, ... }
    sueltos = {}       -- invitado: personajes locales que sobran
    cuerpoPropio = nil -- anfitrion: su propio personaje o vehiculo
    miCuerpo = nil     -- invitado: nombre de su personaje actual
    muerto = nil
    Progreso.reiniciar()
    enMenu, menuVisto = 0, nil
    limpiezas, callado = 0, 0
    valleListo, cuerpoListo = false, false
    miradas, vueltas, ratonAntes = 0, 0, false
end
Conexion.reiniciar()

-- Utilidades ------------------------------------------------------------------

local function biblioteca(ruta)
    return U.buscar(ruta) or error("no existe " .. ruta)
end
local function gs() return biblioteca("/Script/Engine.Default__GameplayStatics") end
local function guardado() return biblioteca("/Script/EasyMultiSave.Default__EMSFunctionLibrary") end

-- FindFirstOf y FindAllOf recorren TODOS los objetos del juego: cada llamada puede notarse
-- como un tiron. Nada que se repita varias veces por segundo debe usarlos.
local giConocida -- la misma desde que arranca el juego hasta que se cierra
local function instancia()
    if not U.valido(giConocida) then giConocida = FindFirstOf("SD_GameInstance_C") end
    return U.valido(giConocida) and giConocida or nil
end

Conexion.instancia = instancia

-- En el menu, Unreal puede dar un cuerpo de relleno (una camara voladora): no cuenta.
local function enJuego(cuerpo)
    if not U.existe(cuerpo) then return false end
    local nombre = cuerpo:GetFullName()
    return not nombre:find("^DefaultPawn ") and not nombre:find("^SpectatorPawn ")
end

-- true cuando alguien que ya jugaba lleva varias revisiones con el menu principal delante.
-- Con personaje y sin raton a la vista no puede estar en el menu. Si no, se busca cada 2 s; una
-- vez encontrado, basta con preguntarle a el.
local function haVueltoAlMenu(jugaba, propio)
    if not jugaba or (enJuego(propio:K2_GetPawn()) and propio.bShowMouseCursor ~= true) then
        enMenu = 0
        return false
    end
    if not (U.valido(menuVisto) and menuVisto:IsInViewport()) then
        rondas = rondas + 1
        menuVisto = rondas % 4 == 0 and FindFirstOf("MenuWidget_C") or nil
    end
    enMenu = U.valido(menuVisto) and menuVisto:IsInViewport() and enMenu + 1 or 0
    if enMenu < 3 then return false end
    enMenu = 0
    return true
end

local function mismo(a, b)
    return U.valido(a) and U.valido(b) and a:GetFullName() == b:GetFullName()
end

-- Los vehiculos no tienen "PlayerDead?": cuentan como vivos.
local function vivo(cuerpo)
    if not U.existe(cuerpo) then return false end
    local ok, muerto = pcall(function() return cuerpo["PlayerDead?"] end)
    return not (ok and muerto == true)
end

local esJugador = U.esPersonaje

-- Al guardar, el personaje escribe su aspecto, posicion e inventario en la partida.
-- Sin esto, el del invitado pisaria los del anfitrion. El juego usa la misma llamada.
local function noGuardar(actor)
    guardado():SetActorSaveProperties(actor, true, false, false, 0)
end

local function modoRaton(mando, si)
    local wbl = biblioteca("/Script/UMG.Default__WidgetBlueprintLibrary")
    if si then wbl:SetInputMode_GameAndUIEx(mando, nil, 0, false, false)
    else wbl:SetInputMode_GameOnly(mando, false) end
    mando.bShowMouseCursor = si
end
Conexion.modoRaton = modoRaton

-- El juego quita el raton al anfitrion cuando otro cierra una ventana: si lo tenia, se le devuelve.
function Conexion.devolverRaton(propio)
    if ratonPropio then modoRaton(propio, true) end
end

-- Devuelve la direccion lista para Unreal, o nil y el motivo.
function Conexion.direccion(texto)
    texto = tostring(texto or ""):gsub("%s+", "")
    if texto == "" then return nil, "falta el código del anfitrión" end
    local id = texto:match("^steam%.(%d+)$") or texto:match("^(%d+)$")
    if id then
        if #id == 17 and id:sub(1, 7) == "7656119" then return "steam." .. id end
        return nil, "el código tiene 17 cifras y empieza por 7656119"
    end
    local a, b, c, d, resto = texto:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)(.*)$")
    if a then
        local puerto = resto:match("^:(%d+)$")
        local bien = resto == "" or (puerto and tonumber(puerto) >= 1 and tonumber(puerto) <= 65535)
        for _, n in ipairs({ a, b, c, d }) do bien = bien and tonumber(n) <= 255 end
        if bien then return texto end
    end
    return nil, "eso no parece un código ni una IP"
end

-- Teclas ----------------------------------------------------------------------

-- Solo desde el menu: abrir otro mapa a mitad de partida perderia lo no guardado.
local function desdeElMenu()
    local gi = instancia()
    if not gi then return nil, "el juego aún no ha terminado de arrancar" end
    if pendiente then return nil, "ya se está abriendo una partida" end
    if U.modo(gi) ~= "solo" then return nil, "ya hay una partida de dos abierta" end
    if U.valido(FindFirstOf("BP_PlayerCharacter_C")) then
        return nil, "primero guarda y vuelve al menú principal"
    end
    return gi
end

-- Con el limite de serie no cabe todo lo que se mueve y los demas avanzan a saltos. Cuenta
-- el menor de los dos: el que pide el invitado y el que admite el anfitrion.
local function ampliarConexion()
    local red = biblioteca("/Script/SteamSockets.Default__SteamSocketsNetDriver")
    red.MaxClientRate, red.MaxInternetClientRate = VELOCIDAD, VELOCIDAD
    biblioteca("/Script/Engine.Default__Player").ConfiguredInternetSpeed = VELOCIDAD
end

-- Unreal junta los envios en 30 tandas por segundo, y el invitado no manda su movimiento mas a
-- menudo de lo que pide el juego: son hasta 33 ms de retraso de mas en cada sentido.
local function quitarTopes(motor)
    biblioteca("/Script/SteamSockets.Default__SteamSocketsNetDriver").MaxNetTickRate = 0 -- 0 = sin tope
    motor.NetClientTicksPerSecond = VECES_POR_SEGUNDO
end

-- El juego configura "SteamSockets.SteamSocketsNetDriver", sin "/Script/": Unreal 5.6 no
-- encuentra la clase y no puede abrir partidas ni conectarse. Se corrige solo en memoria.
local function corregirControlador()
    biblioteca(CONTROLADOR)
    local motor = FindFirstOf("GameEngine")
    if not U.valido(motor) then error("no existe GameEngine") end
    local definiciones = motor.NetDriverDefinitions
    for i = 1, #definiciones do
        if definiciones[i].DefName:ToString() == "GameNetDriver" then
            definiciones[i].DriverClassName = FName(CONTROLADOR)
            U.intentar("ampliar la conexion", ampliarConexion)
            U.intentar("quitar topes de la conexion", function() quitarTopes(motor) end)
            return
        end
    end
    error("el juego no define GameNetDriver")
end

function Conexion.crear()
    local gi, motivo = desdeElMenu()
    if not gi then return U.aviso("No se crea la partida: %s.", motivo) end
    corregirControlador()
    pendiente, conectandoMs = "crear", 0
    gs():OpenLevel(gi, FName(MAPA), true, Config.RED_LOCAL and "listen?bIsLanMatch" or "listen")
end

-- codigo: SteamID64 o IP del anfitrion; sin el, el de config.lua. true si empieza a conectar.
function Conexion.unirse(codigo)
    local gi, motivo = desdeElMenu()
    local destino
    if gi then destino, motivo = Conexion.direccion(codigo or Config.DIRECCION_ANFITRION) end
    if not destino then return U.aviso("No se conecta: %s.", motivo) end
    corregirControlador()
    -- Antes de conectar: si no se puede proteger la partida propia, no se entra.
    guardado():SetCurrentSaveGameName(gi, RANURA_INVITADO)
    fuiInvitado = true
    if Config.GUARDAR_INVITADOS then MiProgreso.conectar(destino) end
    ajustesPropios = { guardar = gi["AllowSaving?"], nueva = gi["NewGame?"] }
    pendiente, conectandoMs = "unirse", 0
    U.aviso("Conectando...")
    gs():OpenLevel(gi, FName(destino), true, destino:find("^steam") and "" or "bIsLanMatch")
    return true
end

-- Cancelar la conexion, dejar la partida del anfitrion o cerrar la propia.
function Conexion.salir()
    local gi = instancia()
    if not gi then return end
    local modo = U.modo(gi)
    if modo == "solo" and pendiente ~= "unirse" then return end
    if modo == "anfitrion" and U.valido(FindFirstOf("BP_PlayerCharacter_C")) then
        return U.aviso("Guarda y vuelve al menú principal antes de cerrar la partida.")
    end
    pendiente = "salir"
    gs():OpenLevel(gi, FName(MAPA), true, "closed") -- "closed" tambien cancela lo que este a medias
end

-- Anfitrion -------------------------------------------------------------------

local function registro(mando)
    local nombre = mando:GetFullName()
    mandos[nombre] = mandos[nombre] or { mando = mando, total = 0, tras = 0 }
    return mandos[nombre]
end

-- Como lo hace el juego en una partida nueva: la ropa y el equipo inicial se piden entre
-- crear el personaje y terminarlo. Devuelve algo no valido si el sitio esta ocupado.
local function nacerConRopa(mando, sitio, equipoInicial)
    local donde = { Translation = sitio, Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local clase = biblioteca(Conexion.CLASES.jugador)
    local nuevo = gs():BeginDeferredActorSpawnFromClass(mando, clase, donde, NO_SI_CHOCA, nil, ESCALA)
    if not U.valido(nuevo) then return nil end
    nuevo["SpawnStartingItems?"] = equipoInicial
    return gs():FinishSpawningActor(nuevo, donde, ESCALA)
end

local function noRepetir(g) -- la misma cuenta dos veces: solo se guarda al primero
    for _, o in pairs(mandos) do
        if o ~= g and o.clave == g.clave and o.cuerpo and not o.sinGuardar and U.existe(o.mando) then g.sinGuardar = true end
    end
end

-- Para saber que equipo guardado es el suyo: su codigo de Steam, que dice su PC, o su nombre.
local function claveDe(g)
    if g.clave and g.cuerpo then return g.clave end -- ya se decidio con su primer personaje
    if not g.clave then
        local nombre = g.mando.PlayerState:GetPlayerName():ToString()
        g.clave = "n_" .. nombre:gsub("[^%w]", "_"):sub(1, 40) .. "_" .. Archivo.suma(nombre)
    end
    noRepetir(g)
    return g.clave
end

local function alPresentarse(mando, codigo)
    if not codigo:match("^7656119%d%d%d%d%d%d%d%d%d%d$") then return end
    local g = registro(mando)
    if g.cuerpo or g.clave then return end
    g.clave = codigo
end

-- Con lo que llevaba la ultima vez en esta partida o, si no hay nada, con el equipo inicial.
local function nacer(g, sitio, guardado)
    local nuevo = nacerConRopa(g.mando, sitio, guardado == nil)
    if not guardado or not U.existe(nuevo) then return nuevo end
    if U.intentar("devolver lo que llevaba", function() Mochilas.poner(nuevo, guardado) end) then
        U.aviso("El invitado vuelve con lo que llevaba.")
        return nuevo
    end
    Mochilas.apartar(g)
    nuevo:K2_DestroyActor()
    return nacerConRopa(g.mando, sitio, true)
end

-- El juego envia la posicion del personaje por dos caminos. Uno es el de Unreal para personajes, que
-- respeta al que lo maneja y suaviza a los demas. El otro es la capsula del cuerpo, que el juego
-- marco para copiarse tal cual: cada envio devolvia al invitado al sitio donde estaba un ping antes,
-- varias veces por segundo. Con uno basta. Para ir sentado en un coche Unreal usa un tercero.
local function posicionPorUnSoloCamino(cuerpo)
    U.intentar("capsula sin copiar", function()
        local c = cuerpo.CapsuleComponent
        if c.bReplicates == true then c:SetIsReplicated(false) end
        if c.bReplicates == true then error("el juego no acepto el cambio") end
    end)
end

-- Que los demas lo vean siempre y con prioridad sobre objetos y zombis.
local function destacar(cuerpo)
    posicionPorUnSoloCamino(cuerpo)
    U.intentar("dar prioridad al personaje", function()
        cuerpo.bAlwaysRelevant = true
        cuerpo.NetPriority = 10
    end)
    U.intentar("frecuencia del personaje", function() cuerpo:SetNetUpdateFrequency(VECES_POR_SEGUNDO) end)
end

-- Al correr, el juego avisa de la velocidad con mensajes que se pueden perder: las dos PCs
-- calculan sitios distintos y el anfitrion lo devuelve atras a tirones. Entre amigos se da
-- por bueno el sitio que dice cada uno.
Conexion.enCoche = function() return false end -- lo pone main.lua: ahi lo lleva el coche
local function fiarseDe(cuerpo, si)
    U.intentar("movimiento del invitado", function()
        local m = cuerpo.CharacterMovement
        m.bIgnoreClientMovementErrorChecksAndCorrection = si
        m.bServerAcceptClientAuthoritativePosition = si and not Conexion.enCoche(cuerpo)
    end)
end

-- Saltar una valla o trepar es la excepcion: ahi el juego coloca al personaje desde el
-- anfitrion y el invitado tiene que obedecer. Ademas el cuerpo tiene que encogerse igual en las
-- dos PCs (la del invitado, en movimiento.lua) o choca con la valla en una de ellas.
local VOLANDO = 5
local TRAS_TREPAR_MS = 1000
local TREPAR_MAXIMO_MS = 3500 -- si dura mas, se perdio el aviso de que ha terminado
local ANDANDO = 1
local hookDeTrepar = false

local function alCambiarMovimiento(cuerpo, movimiento)
    local enCoche = Conexion.enCoche(cuerpo)
    for _, g in pairs(mandos) do
        if g.invitado and g.cuerpo and mismo(g.cuerpo, cuerpo) and enCoche then
            -- Ha subido a mitad del salto: solo hay que devolverle su tamano.
            if g.trepa and movimiento ~= VOLANDO then
                g.trepa, g.trasTrepar = false, nil
                cuerpo.CapsuleComponent:SetCapsuleSize(30, 82, true)
            end
        elseif g.invitado and g.cuerpo and mismo(g.cuerpo, cuerpo) then
            local trepa = movimiento == VOLANDO
            fiarseDe(cuerpo, false)
            g.trepa, g.trasTrepar, g.trepandoMs = trepa, TRAS_TREPAR_MS, 0
            -- Medidas del propio juego al saltar y al terminar.
            cuerpo.CapsuleComponent:SetCapsuleSize(trepa and 15 or 30, trepa and 30 or 82, true)
        end
    end
end

local function engancharTrepar()
    if hookDeTrepar then return end
    hookDeTrepar = true
    U.intentar("enganchar trepar", function()
        RegisterHook(Conexion.CLASES.jugador .. ":Svr_SetMovement", function(contexto, movimiento)
            U.intentar("trepar", function() alCambiarMovimiento(contexto:get(), movimiento:get()) end)
        end)
    end)
end

-- Sin el aviso de que ha terminado, el invitado se quedaria flotando.
local function rescatarDeTrepar(g)
    if not g.trepa or not U.existe(g.cuerpo) then return end
    g.trepandoMs = g.trepandoMs + Conexion.REVISION_MS
    if g.trepandoMs < TREPAR_MAXIMO_MS or g.cuerpo["ClimbingLadder?"] == true then return end
    if g.cuerpo.CharacterMovement.MovementMode ~= VOLANDO then return end
    U.log("El invitado seguía trepando: se le devuelve al suelo.")
    g.cuerpo.CharacterMovement:SetMovementMode(ANDANDO, 0)
    g.cuerpo.CapsuleComponent:SetCapsuleSize(30, 82, true)
    g.trepa, g.trasTrepar = false, TRAS_TREPAR_MS
end

local function revisarTrepar(g)
    U.intentar("rescatar al que trepa", function() rescatarDeTrepar(g) end)
    if not g.trasTrepar or g.trepa then return end
    g.trasTrepar = g.trasTrepar - Conexion.REVISION_MS
    if g.trasTrepar > 0 then return end
    g.trasTrepar = nil
    if U.existe(g.cuerpo) then fiarseDe(g.cuerpo, true) end
end

-- El personaje tiene que ser del invitado desde el principio: el juego apunta a su PRIMER
-- dueno para siempre, y a el le ensena la interfaz y la pantalla de muerte.
local function crearCuerpo(g, centro)
    g.rendido = true -- un solo intento; F7 permite otro
    local nuevo, guardado
    if Config.GUARDAR_INVITADOS then
        U.intentar("leer lo que llevaba", function()
            claveDe(g)
            guardado = Mochilas.leer(g)
        end)
    end
    for intento = 1, 20 do
        local d = Config.DondeAparece(intento)
        if not d then break end
        nuevo = nacer(g, { X = centro.X + d.X, Y = centro.Y + d.Y, Z = centro.Z + d.Z }, guardado)
        if U.existe(nuevo) then break end
    end
    if not U.existe(nuevo) then
        U.aviso("No hay sitio para el invitado. Ve a un lugar abierto, pulsa F7 y dale personaje.")
        return false
    end
    local ok = U.intentar("dar personaje al invitado", function()
        noGuardar(nuevo)
        destacar(nuevo)
        fiarseDe(nuevo, true)
        Movimiento.suavizar(nuevo)
        g.mando:Possess(nuevo)
        if not mismo(g.mando:K2_GetPawn(), nuevo) then error("el juego no acepto el cambio") end
    end)
    -- Cada vez que alguien recibe un personaje, el juego quita el raton AL ANFITRION. Si
    -- tenia un menu abierto, se quedaria sin poder pulsar nada.
    local propio = gs():GetPlayerController(g.mando, 0)
    if ratonPropio then U.intentar("devolver el raton", function() modoRaton(propio, true) end) end
    if not ok then
        nuevo:K2_DestroyActor()
        U.aviso("No se pudo dar personaje al invitado. Pulsa F7 para reintentar.")
        return false
    end
    g.cuerpo, g.rendido, g.sinCuerpo, g.murio = nuevo, false, 0, false
    g.trepa, g.trasTrepar = nil, nil
    Mochilas.haNacido(g)
    U.aviso("El invitado ya tiene personaje.")
    return true
end

local function atender(g)
    if not g.invitado then
        g.invitado = true
        U.aviso("Ha entrado un invitado.")
        if not U.intentar("proteger la partida del anfitrion", function() noGuardar(g.mando) end) then
            g.vetado = true
            U.aviso("Sin personaje para el invitado: podría estropear tu partida guardada.")
        end
    end
    if g.vetado or g.rendido or not esJugador(cuerpoPropio) then return end
    if g.cuerpo then
        revisarTrepar(g)
        -- Muerto: lo decide el con su pantalla. Borrado: se ha quedado sin nada y no puede.
        if U.existe(g.mando:K2_GetPawn()) or (g.murio and U.existe(g.cuerpo)) then g.sinCuerpo = 0 return end
        g.sinCuerpo = (g.sinCuerpo or 0) + Conexion.REVISION_MS
        if g.sinCuerpo >= SIN_CUERPO_MS then crearCuerpo(g, cuerpoPropio:K2_GetActorLocation()) end
        return
    end
    g.total = g.total + Conexion.REVISION_MS
    if g.valle then g.tras = g.tras + Conexion.REVISION_MS end
    if g.tras >= Config.ESPERA_PERSONAJE_MS or g.total >= LIMITE_SIN_AVISO_MS then
        if Config.GUARDAR_INVITADOS and not g.clave then
            g.sinClave = (g.sinClave or 0) + Conexion.REVISION_MS
            if g.sinClave <= ESPERAR_CLAVE_MS then return end
        end
        crearCuerpo(g, cuerpoPropio:K2_GetActorLocation())
    end
end

-- Al morir CUALQUIER personaje el juego quita el control al jugador 0 y le borra las
-- habilidades. Si el muerto es un invitado, al anfitrion se le devuelve todo.
local function cuidarAlAnfitrion(propio)
    local actual = propio:K2_GetPawn()
    if enJuego(actual) then
        if not mismo(actual, cuerpoPropio) and esJugador(actual) then destacar(actual) end
        cuerpoPropio = actual
    end
    local nuevaMuerte = false
    for _, g in pairs(mandos) do
        if g.cuerpo and not g.murio and U.existe(g.cuerpo) and not vivo(g.cuerpo) then
            g.murio, nuevaMuerte = true, true
            U.intentar("olvidar lo que llevaba", function() Mochilas.morir(g) end)
        end
    end
    if not vivo(cuerpoPropio) then return end
    if nuevaMuerte then
        miradas = 4
        if not U.existe(actual) then propio:Possess(cuerpoPropio) end
        U.intentar("devolver el progreso", function() Progreso.reponer(propio) end)
        if ratonPropio then modoRaton(propio, true) end
        limpiezas = LIMPIEZAS
        return U.aviso("El otro jugador ha muerto.")
    end
    ratonPropio = propio.bShowMouseCursor == true
    U.intentar("apuntar el progreso", function() Progreso.apuntar(propio) end)
end

-- El juego dibuja una interfaz por cada personaje que pasa por el jugador 0, y otra de
-- misiones cada vez que toma el control. Tras un cruce quedan encima de la buena.
local function quitarInterfacesSobrantes()
    if limpiezas <= 0 or not esJugador(cuerpoPropio) then return end
    limpiezas = limpiezas - 1
    if limpiezas % 3 ~= 0 then return end -- mirar es caro: cuatro veces en cinco segundos bastan
    for clase, buena in pairs({ BP_Ingame_C = cuerpoPropio.InGameUI, ScopesUI_C = cuerpoPropio.ScopesUI }) do
        for _, w in ipairs(U.valido(buena) and FindAllOf(clase) or {}) do
            if w:IsInViewport() and not mismo(w, buena) then w:RemoveFromParent() end
        end
    end
    local hayMisiones = false
    for _, w in ipairs(FindAllOf("BP_CustomNarrativeDefaultUI_C") or {}) do
        if w:IsInViewport() then
            if hayMisiones then w:RemoveFromParent() end
            hayMisiones = true
        end
    end
end

local function hayInvitado() -- conectado, aunque ya no tenga personaje
    for _, g in pairs(mandos) do
        if g.invitado and U.existe(g.mando) then return true end
    end
    return false
end

-- "Suicidarse", en la pausa del anfitrion, borra los personajes de TODOS. El juego crea ese
-- menu de nuevo cada vez que se abre.
local function esconderSuicidio(propio)
    if not hayInvitado() then return end
    local hud = propio:GetHUD()
    local menu = U.valido(hud) and hud.PauseMenu
    if U.valido(menu) and U.valido(menu.Suicide) then menu.Suicide:SetVisibility(ESCONDIDO) end
end

local function revisarAnfitrion(gi)
    local propio = gs():GetPlayerController(gi, 0)
    if not U.valido(propio) then return end
    -- Al volver al menu, el juego borra tambien el personaje del invitado, que se quedaria
    -- en una partida vacia. Se cierra para los dos; sin invitados, sigue abierta.
    if haVueltoAlMenu(cuerpoPropio, propio) and hayInvitado() then return Conexion.salir() end
    U.intentar("esconder suicidarse", function() esconderSuicidio(propio) end)
    U.intentar("cuidar al anfitrion", function() cuidarAlAnfitrion(propio) end)
    U.intentar("quitar interfaces sobrantes", quitarInterfacesSobrantes)
    for nombre, g in pairs(mandos) do
        if not U.existe(g.mando) then
            mandos[nombre] = nil
            if g.invitado then U.aviso("El invitado se ha ido.") end
        elseif not g.mando:IsLocalController() then
            U.intentar("atender al invitado", function() atender(g) end)
        end
    end
    if Config.GUARDAR_INVITADOS then
        U.intentar("guardar a los invitados", function() Mochilas.revisar(mandos, Conexion.REVISION_MS) end)
    end
end

-- El invitado pide reaparecer y el juego crea el personaje... para el jugador 0, que queda
-- apuntado como dueno. Solo se aprovecha el sitio: se borra y se crea otro para el invitado.
local function alReaparecer(contexto, juntoAOtro)
    local mando = contexto:get()
    if mando:IsLocalController() then return end
    local propio = gs():GetPlayerController(mando, 0)
    local sobrante, anterior = propio:K2_GetPawn(), cuerpoPropio
    if not U.existe(sobrante) or mismo(sobrante, anterior) then return end
    local sitio = sobrante:K2_GetActorLocation()
    if vivo(anterior) then
        propio:Possess(anterior)
        U.intentar("devolver el progreso", function() Progreso.reponer(propio) end)
    else
        propio:UnPossess()
    end
    sobrante:K2_DestroyActor()
    limpiezas = LIMPIEZAS
    if ratonPropio then modoRaton(propio, true) end
    local g = registro(mando)
    if g.vetado or vivo(mando:K2_GetPawn()) then return end -- pulso dos veces
    if juntoAOtro and U.existe(anterior) then sitio = anterior:K2_GetActorLocation() end
    local cadaver = g.cuerpo
    U.intentar("olvidar lo que llevaba", function() Mochilas.morir(g) end)
    if crearCuerpo(g, sitio) and U.existe(cadaver) then cadaver:K2_DestroyActor() end
end

local function engancharReaparecer()
    if hooksDeReaparecer then return end
    hooksDeReaparecer = true
    for _, f in ipairs({ "Svr_RequestRespawn_Random", "Svr_RequestRespawn_SpawnPoint", "Svr_RequestRespawnSuicide" }) do
        U.intentar("enganchar " .. f, function()
            RegisterHook(Conexion.CLASES.mando .. ":" .. f, function(contexto)
                U.intentar("reaparecer", function() alReaparecer(contexto, f == "Svr_RequestRespawn_SpawnPoint") end)
            end)
        end)
    end
end

-- El invitado avisa de cada nivel que termina de cargar.
local function anotarNivel(contexto, info)
    if info.PackageName:ToString():find(VALLE, 1, true) then
        registro(contexto:get()).valle = info.bIsVisible == true
    end
end

function Conexion.engancharNiveles()
    local base = "/Script/Engine.PlayerController:"
    U.intentar("enganchar aviso de nivel", function()
        RegisterHook(base .. "ServerUpdateLevelVisibility", function(contexto, nivel)
            U.intentar("aviso de nivel", function() anotarNivel(contexto, nivel:get()) end)
        end)
    end)
    U.intentar("enganchar aviso de niveles", function()
        RegisterHook(base .. "ServerUpdateMultipleLevelsVisibility", function(contexto, niveles)
            U.intentar("aviso de niveles", function()
                local lista = niveles:get()
                for i = 1, #lista do anotarNivel(contexto, lista[i]) end
            end)
        end)
    end)
end

-- Ctrl+F11: crear ya el personaje del invitado, sin esperar ni contar intentos.
function Conexion.forzarPersonaje()
    local gi = instancia()
    if not gi or U.modo(gi) ~= "anfitrion" then return U.aviso("Eso solo lo puede hacer el anfitrión.") end
    if not esJugador(cuerpoPropio) then return U.aviso("Entra antes en tu partida (y baja del vehículo).") end
    for _, g in pairs(mandos) do
        if g.invitado and not g.vetado and U.existe(g.mando) and not vivo(g.mando:K2_GetPawn()) then
            local cadaver = g.cuerpo
            if U.existe(cadaver) then U.intentar("olvidar lo que llevaba", function() Mochilas.morir(g) end) end
            if crearCuerpo(g, cuerpoPropio:K2_GetActorLocation()) and U.existe(cadaver) then cadaver:K2_DestroyActor() end
        end
    end
end

-- Muerte y reaparicion de cada jugador -------------------------------------------

-- Buscar la pantalla de muerte del juego es caro. Al salir enciende el raton: se mira al encenderse, y de tarde en tarde por
-- si ya lo estaba.
local function tocaMirar(propio, vive)
    local raton = propio.bShowMouseCursor == true
    if (raton and not ratonAntes) or (vive and muerto) then miradas = 4 end
    ratonAntes, vueltas = raton, vueltas + 1
    if miradas > 0 then
        miradas = miradas - 1
        return true
    end
    if not vive and not muerto and (cuerpoPropio or miCuerpo) then return true end
    return raton and vueltas % 10 == 0
end

-- El boton "Respawn" del juego borra los personajes de TODOS antes de crear el nuevo. Por
-- eso su pantalla se cambia por una propia que solo toca al que ha muerto.
local function revisarMuerte(gi)
    if not Conexion.pantallaDeMuerte then return end
    local propio = gs():GetPlayerController(gi, 0)
    if not U.valido(propio) then return end
    local vive = vivo(propio:K2_GetPawn())
    if tocaMirar(propio, vive) then
        for _, w in ipairs(FindAllOf("RespawnScreen_C") or {}) do
            if w:IsInViewport() then
                w:RemoveFromParent()
                if vive then modoRaton(propio, false) else muerto, esperaMs = muerto or "elegir", 0 end
            end
        end
    end
    if vive then muerto = nil end
    if muerto == "reapareciendo" then
        esperaMs = esperaMs + Conexion.REVISION_MS
        if esperaMs >= REPETIR_REAPARECER_MS then muerto = "elegir" end
    end
end

-- alAzar: en un punto cualquiera del valle. Si no, el anfitrion en su punto de reaparicion
-- y el invitado junto al anfitrion.
function Conexion.reaparecer(alAzar)
    local gi = instancia()
    local propio = gi and gs():GetPlayerController(gi, 0)
    if muerto ~= "elegir" or not U.valido(propio) then return end
    muerto, esperaMs = "reapareciendo", 0
    if U.modo(gi) == "anfitrion" then
        local cadaver = cuerpoPropio
        if U.existe(cadaver) and not vivo(cadaver) and esJugador(cadaver) then
            U.intentar("quitar la interfaz del cadaver", function() cadaver:ClearUI() end)
            -- Con "conservar el inventario", si despues murio un invitado, el juego apunto lo de el.
            U.intentar("conservar lo del anfitrion", function()
                if not Mochilas.conserva() then return end
                local k, c = propio.KeepInventory, cadaver.BP_JigMultiplayer
                k.MainJigContainers_15_DA110C204443D2AB30E541A1550FC694 = c.MainJigContainers
                k.MainUIDs_16_CFDC4BBB4BB8861F7FAD1A9EED2D8711 = c.MainContainersIDs
                k.Weights_10_948F84EE41B20820DD51D98A692CD033 = c.InventoryWeight
            end)
            cadaver:K2_DestroyActor()
        end
    end
    if alAzar then propio:Svr_RequestRespawn_Random() else propio:Svr_RequestRespawn_SpawnPoint() end
end

-- Invitado --------------------------------------------------------------------

-- El juego solo prepara el mapa en la PC del anfitrion: al pulsar M, el invitado se quedaba sin
-- interfaz y con el raton suelto. Las marcas de los sitios se piden cuando el mapa ya existe.
local function prepararMapa(cuerpo)
    local mapa = cuerpo.MinimapSystemComponent
    if U.valido(mapa.MapWidget) then return end
    mapa:Event_ConstructMap()
    Ganchos.despues(ESPERA_MAPA_MS, "marcar los sitios del mapa", function()
        for _, p in ipairs(FindAllOf("BP_POIManager_C") or {}) do p:RespawnMarker() end
    end)
end

-- Para doblar la hierba, la PC del invitado manda al anfitrion un mensaje fiable en CADA imagen, y
-- solo sirve para que la vea doblarse el. Si el anfitrion se para unos segundos se juntan mas de los
-- que Unreal admite y corta la conexion.
local function avisosDeHierba(contexto, si)
    local k = biblioteca("/Script/Engine.Default__KismetSystemLibrary")
    local antes = k:GetConsoleVariableBoolValue(HIERBA) == true
    if antes ~= si then
        k:ExecuteConsoleCommand(contexto, HIERBA .. (si and " 1" or " 0"), nil)
        if k:GetConsoleVariableBoolValue(HIERBA) ~= si then error("el juego no acepto el cambio") end
    end
    return antes
end

-- Unos segundos despues de cargar el valle y de recibir personaje, lo que llegue mas tarde: antes
-- el juego aun pone a cero el nivel, y ese cero se guardaria encima de lo bueno.
local function devolverProgreso()
    if not valleListo or not cuerpoListo then return end
    Conexion.conCuerpoPropio(function(mando, cuerpo)
        if MiProgreso.devolver(mando, cuerpo) == false then
            Ganchos.despues(MiProgreso.REPETIR_MS, "devolver tu progreso", devolverProgreso)
        end
    end)
end

local function alTenerCuerpo(propio, cuerpo)
    miCuerpo = cuerpo:GetFullName()
    U.intentar("callar la hierba", function()
        if avisosDeHierba(propio, false) then hierbaPropia = true end
    end)
    U.aviso("Ya tienes personaje.")
    U.intentar("cerrar el menu", function()
        for _, nombre in ipairs({ "MenuWidget_C", "PressAnyKeyWidget_C" }) do
            for _, w in ipairs(FindAllOf(nombre) or {}) do w:RemoveFromParent() end
        end
    end)
    -- El juego hace esto al dar personaje, pero solo en la PC del anfitrion.
    U.intentar("raton y teclado", function() modoRaton(propio, false) end)
    U.intentar("preparar el mapa", function() prepararMapa(cuerpo) end)
    if not Config.GUARDAR_INVITADOS then return end
    cuerpoListo = false
    local este = miCuerpo
    Ganchos.despues(MiProgreso.ESPERA_MS, "devolver tu progreso", function()
        if este ~= miCuerpo then return end -- ya tiene otro: le toca al suyo
        cuerpoListo = true
        devolverProgreso()
    end)
end

local function revisarInvitado(gi)
    if gi["AllowSaving?"] then gi["AllowSaving?"] = false end
    -- Si vuelve al menu desde la pausa, el juego lo deja conectado: se corta del todo.
    local propio = gs():GetPlayerController(gi, 0)
    if not U.valido(propio) then return end
    if haVueltoAlMenu(miCuerpo, propio) then return Conexion.salir() end
    for i = #sueltos, 1, -1 do
        local s = sueltos[i]
        s.ms = s.ms + Conexion.REVISION_MS
        if not U.valido(s.actor) then
            table.remove(sueltos, i)
        elseif s.ms >= VIDA_SUELTO_MS then
            table.remove(sueltos, i)
            U.intentar("quitar personaje suelto", function() s.actor:K2_DestroyActor() end)
        end
    end
    if Config.GUARDAR_INVITADOS and not miCuerpo then
        if callado <= 0 then
            callado = ESPERAR_CLAVE_MS
            Correo.pedir(propio, "soy", Codigo.propio() or "0")
        end
        callado = callado - Conexion.REVISION_MS
    end
    local cuerpo = propio:K2_GetPawn()
    -- Vuelve a pasar con otro personaje cada vez que el invitado reaparece.
    if cuerpo and esJugador(cuerpo) and not cuerpo:HasAuthority() and cuerpo:GetFullName() ~= miCuerpo then
        alTenerCuerpo(propio, cuerpo)
    end
end

-- Avisos de main.lua ----------------------------------------------------------

-- Justo DESPUES del BeginPlay de cada clase de Conexion.CLASES.
Conexion.alNacer = {
    mando = function(mando, modo)
        if modo ~= "anfitrion" then return end
        engancharReaparecer()
        registro(mando) -- aun no se sabe si es local: se mira en la revision
    end,
    nivel = function(_, modo)
        if modo ~= "invitado" then return end
        -- El nivel acaba de pedir el menu y la pantalla se esta fundiendo a negro:
        -- pedir ahora el valle sustituye al menu, con la pantalla de carga del juego.
        instancia():Event_LoadLevel(FName(VALLE))
    end,
    valle = function(_, modo)
        if modo ~= "invitado" and Config.GUARDAR_INVITADOS then
            local gi = instancia()
            Mochilas.empezar(gi, gi["NewGame?"] == true) -- enseguida el juego le quita la marca
        end
        if modo ~= "invitado" then return end
        -- Dentro de 2 s el juego creara un personaje local. Como "partida nueva" no
        -- carga encima los objetos ni el inventario de la partida del invitado.
        local gi = instancia()
        gi["NewGame?"] = true
        gi["AllowSaving?"] = false
        if not Config.GUARDAR_INVITADOS then return end
        Ganchos.despues(MiProgreso.ESPERA_MS, "devolver tu progreso", function()
            valleListo = true
            devolverProgreso()
        end)
    end,
    jugador = function(actor, modo)
        if modo == "anfitrion" then return engancharTrepar() end
        if modo == "invitado" and actor:HasAuthority() then
            sueltos[#sueltos + 1] = { actor = actor, ms = 0 }
        end
    end,
}

function Conexion.alCargarMapa() mapaCargado = true end

local function comprobarCarga(gi, modo)
    mapaCargado = false
    local pedido = pendiente
    pendiente = nil
    local aSalvo = modo == "solo" and MiProgreso.cerrar()
    if pedido == "crear" then
        U.aviso(modo == "anfitrion" and "Partida abierta. Pasa tu código a los demás."
            or "El juego no pudo abrir la partida. ¿Está Steam abierto?")
    elseif pedido == "unirse" then
        U.aviso(modo == "invitado" and "Conectado. Cargando el valle ..." or "No se pudo conectar. ¿Está el anfitrión dentro de su partida?")
    elseif pedido == "salir" then
        U.aviso("Has salido de la partida de dos.")
    elseif fuiInvitado and modo == "solo" then
        U.aviso("Se ha perdido la conexión con el anfitrión.%s", aSalvo and " Tu progreso queda guardado." or "")
    end
    if fuiInvitado and modo == "solo" then
        fuiInvitado = false
        -- El juego los pone al entrar en partida; se devuelven por si acaso.
        gi["AllowSaving?"], gi["NewGame?"] = ajustesPropios.guardar, ajustesPropios.nueva
        guardado():SetCurrentSaveGameName(gi, "") -- la ranura normal del juego
        if hierbaPropia then U.intentar("devolver la hierba", function() avisosDeHierba(gi, true) end) end
        hierbaPropia = false
    end
end

function Conexion.revisar()
    U.intentar("revisar conexion", function()
        local gi = instancia()
        if not gi then return end
        local modo = U.modo(gi)
        if mapaCargado then comprobarCarga(gi, modo) end
        if pendiente then
            conectandoMs = conectandoMs + Conexion.REVISION_MS
            if conectandoMs >= LIMITE_CONECTAR_MS then
                conectandoMs = 0
                if pendiente == "unirse" then Conexion.salir() else pendiente = nil end
            end
        end
        if modo == "anfitrion" then revisarAnfitrion(gi)
        -- Mientras conecta, Unreal ya se considera invitado, pero sigue en su menu.
        elseif modo == "invitado" and not pendiente then revisarInvitado(gi) end
        if modo ~= "solo" and not pendiente then
            Movimiento.tiempoNormal(gi)
            U.intentar("revisar la muerte", function() revisarMuerte(gi) end)
        end
    end)
end

-- Resumen para las pantallas.
function Conexion.estado()
    local gi = instancia()
    if not gi then return { modo = "solo" } end
    local propio = gs():GetPlayerController(gi, 0)
    local cuerpo = U.valido(propio) and propio:K2_GetPawn()
    cuerpo = U.valido(cuerpo) and cuerpo or nil
    return {
        modo = pendiente ~= "unirse" and U.modo(gi) or "solo",
        fase = pendiente == "unirse" and "conectando" or nil,
        cuerpo = cuerpo,
        conCuerpo = miCuerpo ~= nil,
        muerto = muerto,
        conPuntoPropio = muerto ~= nil and propio.RespawnPointEnabled == true,
        enPartida = esJugador(cuerpo) or U.existe(cuerpoPropio),
    }
end

-- Varias veces por segundo, para el movimiento: solo lo imprescindible.
function Conexion.revisarMovimiento()
    U.intentar("revisar movimiento", function()
        local gi = instancia()
        if not gi or pendiente then return end
        local modo = U.modo(gi)
        if modo == "solo" then return end
        local propio = gs():GetPlayerController(gi, 0)
        if not U.valido(propio) then return end
        local mandosInvitados = {}
        if modo == "anfitrion" then
            for _, g in ipairs(Conexion.invitados()) do mandosInvitados[#mandosInvitados + 1] = g.mando end
        end
        Movimiento.revisar(modo, propio, propio:K2_GetPawn(), esJugador, mandosInvitados)
    end)
end

-- Barato, para preguntarlo en cada imagen: solo con personaje en la partida de otro.
function Conexion.soyInvitado() return miCuerpo ~= nil and not pendiente end

-- El modo y, en cooperativo, el mando y el personaje de esta PC (nil si no tiene).
function Conexion.propio()
    local gi = instancia()
    if not gi or pendiente then return "solo" end
    local modo = U.modo(gi)
    if modo == "solo" then return modo end
    local propio = gs():GetPlayerController(gi, 0)
    if not U.valido(propio) then return modo end
    local cuerpo = propio:K2_GetPawn()
    return modo, propio, esJugador(cuerpo) and cuerpo or nil
end

-- accion(mando, cuerpo) con los de esta PC, solo si esta jugando en cooperativo.
function Conexion.conCuerpoPropio(accion)
    local gi = instancia()
    if not gi or pendiente or U.modo(gi) == "solo" then return end
    local propio = gs():GetPlayerController(gi, 0)
    local cuerpo = U.valido(propio) and propio:K2_GetPawn()
    if cuerpo and esJugador(cuerpo) then accion(propio, cuerpo) end
end

-- Milisegundos que tarda en ir y volver un mensaje entre ese jugador y el anfitrion; nil si no
-- se sabe. El anfitrion no tiene (no viaja): en la PC de un invitado, para el vale el propio.
local function ping(ficha, miFicha)
    local ms = 0
    U.intentar("leer el ping", function()
        ms = ficha:GetPingInMilliseconds()
        if ms < 1 and U.valido(miFicha) then ms = miFicha:GetPingInMilliseconds() end
    end)
    return ms >= 1 and math.floor(ms + 0.5) or nil
end

-- Los demas jugadores, en cualquiera de las dos PCs: lista de { nombre, cuerpo, muerto, ping }.
function Conexion.companeros()
    local lista, gi = {}, instancia()
    local partida, propio = gi and gs():GetGameState(gi), gi and gs():GetPlayerController(gi, 0)
    if not U.valido(partida) or not U.valido(propio) then return lista end
    local jugadores = partida.PlayerArray
    for i = 1, #jugadores do
        local j = jugadores[i]
        if U.valido(j) and not mismo(j, propio.PlayerState) then
            local cuerpo = j.PawnPrivate
            cuerpo = U.valido(cuerpo) and cuerpo or nil
            lista[#lista + 1] = { nombre = j:GetPlayerName():ToString(), cuerpo = cuerpo, muerto = not vivo(cuerpo),
                ping = ping(j, propio.PlayerState) }
        end
    end
    return lista
end

-- Quien esta en la partida, para la sala de espera: lista de { nombre, estado }.
function Conexion.sala()
    local lista, gi = {}, instancia()
    local partida = gi and gs():GetGameState(gi)
    if not U.valido(partida) then return lista end
    local valles = {}
    for _, g in pairs(mandos) do
        if g.invitado and U.existe(g.mando) and U.valido(g.mando.PlayerState) then
            valles[g.mando.PlayerState:GetFullName()] = g.valle and "listo" or "cargando el valle"
        end
    end
    local jugadores = partida.PlayerArray
    for i = 1, #jugadores do
        local j = jugadores[i]
        if U.valido(j) then
            local estado = U.existe(j.PawnPrivate) and "jugando" or valles[j:GetFullName()] or "en la sala"
            lista[#lista + 1] = { nombre = j:GetPlayerName():ToString(), estado = estado, ping = ping(j) }
        end
    end
    return lista
end

-- Los personajes a pie de todos los jugadores, incluido el propio.
function Conexion.cuerpos()
    local lista, gi = {}, instancia()
    local partida = gi and gs():GetGameState(gi)
    if not U.valido(partida) then return lista end
    local jugadores = partida.PlayerArray
    for i = 1, #jugadores do
        local j = jugadores[i]
        local cuerpo = U.valido(j) and j.PawnPrivate
        if cuerpo and esJugador(cuerpo) then lista[#lista + 1] = cuerpo end
    end
    return lista
end

-- Invitados que ya tienen personaje: lista de { mando, sitio }.
function Conexion.invitados()
    local lista = {}
    for _, g in pairs(mandos) do
        if g.invitado and U.existe(g.mando) then
            local cuerpo = g.mando:K2_GetPawn()
            if U.existe(cuerpo) then
                lista[#lista + 1] = { mando = g.mando, sitio = cuerpo:K2_GetActorLocation() }
            end
        end
    end
    return lista
end

function Conexion.enganchar()
    Correo.atender("soy", alPresentarse)
    Mochilas.enganchar(function() return mandos end)
end

-- En la PC del invitado, de vez en cuando.
function Conexion.guardarProgreso()
    if Conexion.soyInvitado() then Conexion.conCuerpoPropio(function(mando) MiProgreso.guardar(mando) end) end
end

function Conexion.resumen()
    local invitados, cuerpos, copiadas = 0, 0, 0
    for _, g in pairs(mandos) do
        if g.invitado then invitados = invitados + 1 end
        if vivo(g.cuerpo) then
            cuerpos = cuerpos + 1
            if g.cuerpo.CapsuleComponent.bReplicates == true then copiadas = copiadas + 1 end
        end
    end
    local gi = instancia()
    return string.format("conexion: modo %s, %d invitados, %d con personaje, %d con la posicion por dos caminos (anfitrion), personaje propio %s (invitado)",
        tostring(gi and U.modo(gi)), invitados, cuerpos, copiadas, miCuerpo and "si" or "no")
end

return Conexion
