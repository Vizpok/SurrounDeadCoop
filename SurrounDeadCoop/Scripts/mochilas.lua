-- Lo que lleva encima cada invitado, guardado en la PC del anfitrion.
--
-- El juego solo guarda al jugador 0. Aqui se copia el inventario de los demas en archivos
-- aparte, con la misma clase y del mismo modo que el juego guarda el suyo, y se les devuelve
-- cuando vuelven a la misma partida. No se toca nada de la partida del anfitrion.
--
-- Se devuelve siempre lo ultimo que llevaban, tambien si el anfitrion no guardo: puede repetirse
-- algun objeto que el mundo tambien recuerda, pero nadie pierde lo suyo.
local U = require("util")
local Archivo = require("archivo")
local Ganchos = require("ganchos")

local Mochilas = {}

local CLASE = "/Game/JigSInventory/Jigsaw/Components/Save/BP_JigMPComponentSave.BP_JigMPComponentSave_C"
local AYUDANTE = "/Game/JigSInventory/Jigsaw/Components/BP_JigHelperComp.BP_JigHelperComp_C"
local MANDO = "/Game/Blueprints/BP_PlayerController.BP_PlayerController_C"
local OBJETOS = "ContainerItems_16_16E3D87B4C0AC5D6C9C861B96B5ABA8B"
local INFORME = "ItemInfo_25_937A083B4BD3D9B590E0A69C76A4F6F7"
local CUANTOS = "Count_8_DD79AF2A46126A338C8DCCB4616D91CD"
local CUAL = "ItemID_28_01CA27D84AF7D1014D9E2E83894C1848"
local ACTOR = "PickupRef_20_A3E97763428AC84AF4DBB8A56CFAC657"
local PROVISIONAL = "Coop_tmp"
local MUNDOS = "CoopMundos.txt" -- [suma del nombre de la partida] = mundo
local CADA_MS, PRIMERA_MS = 30000, 8000

local mundo     -- numero de la partida abierta; nil sin partida
local ranura    -- nombre con el que se guardo por ultima vez
local mundos    -- lo escrito en MUNDOS
local muertos = {} -- [clave] = true: ha muerto y el anfitrion aun no ha guardado
local averia    -- por que se ha dejado de guardar, si algo no cuadra
local cuantas, peorMs = 0, 0

local function gs() return U.buscar("/Script/Engine.Default__GameplayStatics") end
local function ruta(nombre) return Archivo.CARPETA .. "SaveGames/" .. nombre .. ".sav" end
local function nombreDe(clave) return "Coop_" .. mundo .. "_" .. clave end

-- El mundo de cada partida -------------------------------------------------------------------

local function ranuraActual(contexto)
    local nombre = ""
    U.intentar("leer el nombre de la partida", function()
        local r = {}
        U.buscar("/Script/EasyMultiSave.Default__EMSFunctionLibrary"):GetSlotInfoSaveGame(contexto, r)
        local t = r.SaveGameName
        nombre = type(t) == "string" and t or t:ToString()
    end)
    return nombre
end

-- El juego cambia el nombre al guardar solo, al guardar rapido o en otro hueco: sigue siendo el
-- mismo mundo.
local function apuntarRanura(nombre)
    ranura = nombre
    local k = Archivo.suma(nombre)
    if mundos[k] == mundo then return end
    mundos[k] = mundo
    if not Archivo.escribir(Archivo.CARPETA .. MUNDOS, mundos) then error("no se pudo escribir " .. MUNDOS) end
end

-- El valle acaba de cargar en la PC del anfitrion. nueva: ha empezado una partida, no la continua.
function Mochilas.empezar(contexto, nueva)
    mundo, averia, ranura, muertos = nil, nil, nil, {}
    mundos = Archivo.leer(Archivo.CARPETA .. MUNDOS) or {}
    local nombre = ranuraActual(contexto)
    mundo = not nueva and mundos[Archivo.suma(nombre)] or string.format("%.0f", Archivo.fecha())
    -- Una nueva empieza con el nombre de serie, que puede ser el de otra partida guardada: se apunta
    -- cuando el juego la guarde.
    if not nueva then apuntarRanura(nombre) end
    U.log("Partida '%s'%s: mundo %s para lo que llevan los invitados.", nombre, nueva and " (nueva)" or "", mundo)
end

-- Copiar y devolver --------------------------------------------------------------------------

-- Compartimentos, objetos, unidades y objetos que el juego reconoce.
local function medida(contenedores)
    local objetos, unidades, conocidos = 0, 0, 0
    for i = 1, #contenedores do
        local lista = contenedores[i][OBJETOS]
        for j = 1, #lista do
            local o = lista[j][INFORME]
            objetos, unidades = objetos + 1, unidades + o[CUANTOS]
            if U.valido(o[CUAL]) then conocidos = conocidos + 1 end
        end
    end
    return string.format("%d/%d/%.0f/%d", #contenedores, objetos, unidades, conocidos)
end

local function claseDelGuardado() return U.buscar(CLASE) or error("el juego no tiene cargada la clase del guardado") end

local function cargar(nombre)
    local clase = claseDelGuardado()
    local s = gs():LoadGameFromSlot(nombre, 0)
    return U.valido(s) and s:IsA(clase) and #s.JigContainers > 0 and #s.MainUIDs > 0 and s or nil
end

-- Todo seguido: nada protege la copia del recolector de basura de Unreal entre dos imagenes.
local function copiar(cuerpo, destino, comprobar)
    local c = cuerpo.BP_JigMultiplayer
    local n, m = #c.MainJigContainers, #c.MainContainersIDs
    if n == 0 or m == 0 then return false end -- aun sin preparar
    local s = gs():CreateSaveGameObject(claseDelGuardado())
    s.JigContainers, s.MainUIDs, s.Weights = c.MainJigContainers, c.MainContainersIDs, c.InventoryWeight
    -- Cada objeto apunta a un actor de esta sesion: en otra, ese nombre puede ser otra cosa.
    for i = 1, #s.JigContainers do
        local lista = s.JigContainers[i][OBJETOS]
        for j = 1, #lista do lista[j][ACTOR] = nil end
    end
    if gs():SaveGameToSlot(s, PROVISIONAL, 0) ~= true then error("el juego no pudo escribir la copia") end
    if comprobar then
        local leida = cargar(PROVISIONAL)
        local antes, despues = medida(c.MainJigContainers), leida and medida(leida.JigContainers) or "nada"
        if antes ~= despues or #leida.MainUIDs ~= m then
            averia = string.format("la copia no es igual (%s y %s)", antes, despues)
            Archivo.borrar(ruta(PROVISIONAL))
            error(averia)
        end
        U.log("Copia de lo que lleva un invitado comprobada: %s.", antes)
    end
    if not Archivo.cambiar(ruta(PROVISIONAL), ruta(destino)) then error("no se pudo cambiar la copia") end
    return true
end

-- Vale tambien mientras el juego lo esta borrando: ahi U.existe ya dice que no.
local function muerto(cuerpo) return cuerpo["PlayerDead?"] == true or cuerpo:ActorHasTag(FName("Dead")) == true end

-- g: el registro de un invitado en conexion.lua. Un cadaver no se guarda: sus cosas ya estan en
-- la bolsa que ha dejado en el suelo.
function Mochilas.guardar(g)
    if not mundo or averia or not g.clave or g.sinGuardar or not U.valido(g.cuerpo) then return end
    if muerto(g.cuerpo) then return Mochilas.morir(g) end
    local antes = U.reloj()
    U.intentar("guardar lo que lleva un invitado", function()
        if copiar(g.cuerpo, nombreDe(g.clave), not g.comprobado) then
            g.comprobado, cuantas = true, cuantas + 1
        end
    end)
    peorMs = math.max(peorMs, 1000 * (U.reloj() - antes))
end

-- Con esa dificultad el juego no deja bolsa: le devuelve lo suyo al anfitrion, y solo a el.
function Mochilas.conserva()
    local k = U.buscar("/Script/Engine.Default__KismetSystemLibrary")
    return k:GetConsoleVariableBoolValue("Difficulty.KeepInventory") == true
        and k:GetConsoleVariableBoolValue("Difficulty.LoseAllItemsOnDeath") ~= true
end

local function objetos(s)
    local n = 0
    for i = 1, #s.JigContainers do n = n + #s.JigContainers[i][OBJETOS] end
    return n
end

-- La copia no se borra hasta que el anfitrion guarde: si sale sin guardar, el mundo vuelve atras y
-- la bolsa del suelo desaparece.
function Mochilas.morir(g)
    if not mundo or not g.clave or g.sinGuardar then return end
    if Mochilas.conserva() then
        if not averia and U.valido(g.cuerpo) then copiar(g.cuerpo, nombreDe(g.clave), false) end
        return
    end
    local r, antes = ruta(nombreDe(g.clave)), ruta(nombreDe(g.clave) .. "_antes")
    local cambia = Archivo.hay(r)
    if cambia and muertos[g.clave] then -- otra muerte sin guardar entre medias: queda la que tenga mas
        cambia = false
        U.intentar("comparar las dos muertes", function()
            local vieja, ultima = cargar(nombreDe(g.clave) .. "_antes"), cargar(nombreDe(g.clave))
            cambia = ultima ~= nil and (not vieja or objetos(ultima) >= objetos(vieja))
        end)
    end
    if cambia then
        Archivo.borrar(antes)
        muertos[g.clave] = Archivo.renombrar(r, antes) == true
    end
    Archivo.quitar(r)
end

-- Murio y el anfitrion salio sin guardar: vale lo de antes, salvo que despues llegara a llevar mas.
local function deshacerMuerte(g)
    local n = nombreDe(g.clave)
    local r, antes = ruta(n), ruta(n .. "_antes")
    if muertos[g.clave] or not Archivo.hay(antes) then return end
    local vieja, ultima = cargar(n .. "_antes"), Archivo.hay(r) and cargar(n) or nil
    if vieja and (not ultima or objetos(ultima) < objetos(vieja)) then Archivo.cambiar(antes, r)
    else Archivo.borrar(antes) end
end

-- Lo que no se puede usar no se borra: se deja al lado.
function Mochilas.apartar(g)
    local r = ruta(nombreDe(g.clave))
    U.log("No se puede usar la copia %s: se aparta.", nombreDe(g.clave))
    Archivo.borrar(r .. ".ilegible")
    Archivo.renombrar(r, r .. ".ilegible")
end

-- Lo guardado, para ponerselo en esta misma imagen; nil si le toca el equipo inicial.
function Mochilas.leer(g)
    if not mundo or averia or not g.clave or g.sinGuardar then return nil end
    deshacerMuerte(g)
    local r = ruta(nombreDe(g.clave))
    for _ = 1, 2 do -- la ultima y, si no se lee, la anterior
        if not Archivo.hay(r) then Archivo.renombrar(r .. ".bak", r) end
        if not Archivo.hay(r) then return nil end
        local s = cargar(nombreDe(g.clave))
        if s then return s end
        Mochilas.apartar(g)
    end
end

-- Con el personaje ya creado, sin equipo inicial, y antes de que tenga dueno.
function Mochilas.poner(cuerpo, s)
    local c = cuerpo.BP_JigMultiplayer
    if #s.MainUIDs ~= #c.MainContainersIDs then error("la copia es de otra version del juego") end
    c.MainJigContainers, c.MainContainersIDs, c.InventoryWeight = s.JigContainers, s.MainUIDs, s.Weights
    if medida(c.MainJigContainers) ~= medida(s.JigContainers) then error("no se copio entera") end
    c:FixUpReferences()
end

-- Cuando ----------------------------------------------------------------------------------------

function Mochilas.haNacido(g)
    g.nombreCuerpo, g.paraCopiaMs, g.comprobado = g.cuerpo:GetFullName(), PRIMERA_MS, false
end

-- Como mucho una copia por revision: escribir en el disco cuesta.
function Mochilas.revisar(invitados, ms)
    if not mundo then return end
    local hecha = false
    for _, g in pairs(invitados) do
        if g.paraCopiaMs and U.existe(g.cuerpo) then
            g.paraCopiaMs = g.paraCopiaMs - ms
            if g.paraCopiaMs <= 0 and not hecha then
                g.paraCopiaMs, hecha = CADA_MS, true
                Mochilas.guardar(g)
            end
        end
    end
end

-- invitados(): los registros de conexion.lua.
function Mochilas.enganchar(invitados)
    -- Al irse un invitado, al volver el anfitrion al menu y al cerrar el juego.
    Ganchos.poner("anfitrion", AYUDANTE, "ReceiveEndPlay", function(ayudante)
        local dueno = ayudante:GetOwner()
        if not mundo or not U.valido(dueno) then return end
        local nombre = dueno:GetFullName()
        for _, g in pairs(invitados()) do
            if g.nombreCuerpo == nombre then
                g.nombreCuerpo = nil
                return Mochilas.guardar(g)
            end
        end
    end)
    local function alGuardar(mando)
        if not mundo then return end
        for clave in pairs(muertos) do Archivo.borrar(ruta(nombreDe(clave) .. "_antes")) end
        muertos = {}
        local nombre = ranuraActual(mando)
        if nombre ~= ranura then apuntarRanura(nombre) end
    end
    Ganchos.poner("anfitrion", MANDO, "SaveGameToSlot", alGuardar)
    -- Tambien jugando solo: si guarda la partida con otro nombre, o una nueva encima, hay que saberlo.
    Ganchos.poner("solo", MANDO, "SaveGameToSlot", alGuardar)
end

function Mochilas.resumen()
    return string.format("equipo de los invitados: mundo %s, %d copias, la más lenta %.0f ms%s", tostring(mundo),
        cuantas, peorMs, averia and "; PARADO: " .. averia or "")
end

return Mochilas
