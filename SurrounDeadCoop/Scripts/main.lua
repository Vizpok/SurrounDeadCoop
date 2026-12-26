-- SurrounDeadCoop: BORRADOR. Probado como anfitrion con una sola PC; falta con dos.
-- Requiere UE4SS 4.0 o posterior (Unreal 5.6). Debe estar en las DOS PCs.
local Config = require("config")
local U = require("util")
local Objetos = require("objetos")
local Zombis = require("zombis")
local Correo = require("correo")
local ZombisRed = require("zombis_red")
local JugadoresRed = require("jugadores_red")
local Heridos = require("heridos")
local Movimiento = require("movimiento")
local Durabilidad = require("durabilidad")
local Equipo = require("equipo")
local Interaccion = require("interaccion")
local Conexion = require("conexion")
local Pantallas = require("pantallas")

local NECESARIAS = {
    "RegisterBeginPlayPreHook", "RegisterBeginPlayPostHook", "RegisterLoadMapPreHook",
    "RegisterLoadMapPostHook", "LoopInGameThreadWithDelay", "ExecuteInGameThread",
}
for _, nombre in ipairs(NECESARIAS) do
    if type(_G[nombre]) ~= "function" then
        U.log("Falta %s: hace falta UE4SS 4.0 o posterior. Mod detenido.", nombre)
        return
    end
end

-- Clasifica cada clase una sola vez: "objeto", "zombi", "jefe", una de Conexion.CLASES o false.
local tipos = {}
local function clasificar(clase, ruta)
    local tipo = tipos[ruta]
    if tipo == nil then
        tipo = false
        for _, base in ipairs(Objetos.BASES) do
            local c = U.buscar(base.clase)
            if c and clase:IsChildOf(c) then tipo = "objeto" end
        end
        local z = U.buscar(Zombis.CLASE)
        if z and clase:IsChildOf(z) then tipo = "zombi" end
        local j = U.buscar(ZombisRed.JEFE)
        if j and clase:IsChildOf(j) then tipo = "jefe" end
        for nombre, rutaClase in pairs(Conexion.CLASES) do
            local c = U.buscar(rutaClase)
            if c and clase:IsChildOf(c) then tipo = nombre end
        end
        tipos[ruta] = tipo
    end
    return tipo
end

-- acciones: [tipo] = funcion. Un solo aviso para todas: nacen miles de actores.
local function alNacer(acciones)
    return function(contexto)
        U.intentar("BeginPlay", function()
            local actor = contexto:get()
            local clase = actor:GetClass()
            local ruta = clase:GetFullName()
            local accion = acciones[clasificar(clase, ruta)]
            if not accion then return end
            local modo = U.modo(actor)
            if modo == "solo" then return end -- la partida individual no se toca
            accion(actor, clase, ruta, modo)
        end)
    end
end
local despuesDeNacer = {}

if Config.REPLICAR_OBJETOS then
    RegisterBeginPlayPreHook(alNacer({ objeto = Objetos.alNacer }))
    ExecuteInGameThread(Objetos.prepararClases)
end

if Config.MUERTE_ZOMBI then
    LoopInGameThreadWithDelay(Config.REVISION_ZOMBIS_MS, Zombis.revisarTodos)
end

-- Los avisos viajan a los invitados que conoce la conexion: sin ella no hay a quien.
local zombisEnRed = Config.CONEXION and (Config.ASPECTO_ZOMBI or Config.ATAQUES_ZOMBI)
if zombisEnRed then
    ZombisRed.engancharMensajes()
    LoopInGameThreadWithDelay(ZombisRed.REVISION_ASPECTO_MS, function()
        U.intentar("revisar zombis en red", function() ZombisRed.revisar(Conexion.invitados()) end)
    end)
    if Config.ATAQUES_ZOMBI then
        LoopInGameThreadWithDelay(Config.REVISION_ANIMACION_MS, ZombisRed.revisarAnimaciones)
    end
    despuesDeNacer.jefe = function(actor, _, _, modo) ZombisRed.alNacer(actor, modo) end
end
if Config.MUERTE_ZOMBI or zombisEnRed then
    despuesDeNacer.zombi = function(actor, _, _, modo)
        if Config.MUERTE_ZOMBI then Zombis.alNacer(actor, modo) end
        if zombisEnRed then ZombisRed.alNacer(actor, modo) end
    end
end

if Config.CONEXION and Config.ASPECTO_JUGADOR then
    JugadoresRed.engancharMensajes()
    LoopInGameThreadWithDelay(JugadoresRed.REVISION_MS, function()
        U.intentar("revisar personajes en red", function()
            local invitados = Conexion.invitados()
            JugadoresRed.revisar(invitados, #invitados > 0 and Conexion.cuerpos() or {})
        end)
    end)
end

if Config.CONEXION and Config.HERIDOS then
    Heridos.cuerpos = Conexion.cuerpos
    Heridos.engancharMensajes()
    LoopInGameThreadWithDelay(Heridos.REVISION_MS, function()
        U.intentar("revisar heridos", function()
            local e = Conexion.estado()
            Heridos.revisar(e.modo, Conexion.invitados(), e.cuerpo)
        end)
    end)
end

if Config.CONEXION then
    LoopInGameThreadWithDelay(Correo.REPARTO_MS, Correo.repartir)
    for tipo, accion in pairs(Conexion.alNacer) do
        despuesDeNacer[tipo] = function(actor, _, _, modo)
            if tipo == "jugador" and modo == "anfitrion" and Config.HERIDOS then Heridos.enganchar() end
            if tipo == "jugador" then Movimiento.enganchar() end
            if tipo == "jugador" and modo == "invitado" then
                Durabilidad.enganchar()
                Movimiento.suavizar(actor)
            end
            accion(actor, modo)
        end
    end
    Conexion.engancharNiveles()
    Movimiento.engancharMensajes()
    LoopInGameThreadWithDelay(Movimiento.REVISION_MS, Conexion.revisarMovimiento)
    LoopInGameThreadWithDelay(Conexion.REVISION_MS, Conexion.revisar)
    LoopInGameThreadWithDelay(Equipo.REVISION_MS, function()
        U.intentar("revisar el equipo", function()
            if Conexion.estado().modo == "invitado" then Equipo.revisar(Conexion.cuerpos()) end
        end)
    end)

    LoopInGameThreadWithDelay(Interaccion.REVISION_MS, function()
        U.intentar("revisar textos", function() Conexion.conCuerpoPropio(Interaccion.revisar) end)
    end)

    local function tecla(cual, nombre, accion, sinControl)
        local function pulsada()
            ExecuteInGameThread(function()
                -- Sin U.intentar: aqui hay que avisar cada vez que se pulsa.
                local ok, err = pcall(accion)
                if not ok then U.log("FALLO al %s: %s", nombre, tostring(err)) end
            end)
        end
        if sinControl then RegisterKeyBind(cual, pulsada)
        else RegisterKeyBind(cual, { ModifierKey.CONTROL }, pulsada) end
    end
    tecla(Key.F9, "crear partida", Conexion.crear)
    tecla(Key.F10, "unirse", function() Conexion.unirse() end)
    tecla(Key.F11, "forzar personaje", Conexion.forzarPersonaje)

    if Config.PANTALLAS then
        U.alAvisar = Pantallas.avisar
        Conexion.pantallaDeMuerte = true
        LoopInGameThreadWithDelay(Pantallas.REVISION_MS, Pantallas.revisar)
        LoopInGameThreadWithDelay(Pantallas.MARCAS_MS, Pantallas.moverMarcas)
        tecla(Key.F7, "abrir el panel", Pantallas.alternarPanel, true)
    end
end

RegisterBeginPlayPostHook(alNacer(despuesDeNacer))

RegisterLoadMapPreHook(function()
    if Config.REPLICAR_OBJETOS then Objetos.prepararClases() end
    Objetos.reiniciar()
    Zombis.reiniciar()
    Correo.reiniciar()
    ZombisRed.reiniciar()
    JugadoresRed.reiniciar()
    Heridos.reiniciar()
    Pantallas.reiniciar()
    Movimiento.reiniciar()
    Equipo.reiniciar()
    Interaccion.reiniciar()
    Conexion.reiniciar()
end)

-- Al terminar de cargar ya existe la GameInstance donde anclar las clases.
RegisterLoadMapPostHook(function()
    if Config.REPLICAR_OBJETOS then Objetos.prepararClases() end
    Conexion.alCargarMapa()
end)

-- Ctrl+F8: resumen en UE4SS.log, para comparar las dos PCs.
RegisterKeyBind(Key.F8, { ModifierKey.CONTROL }, function()
    U.log(Objetos.resumen())
    U.log(Zombis.resumen())
    U.log(ZombisRed.resumen())
    U.log(JugadoresRed.resumen())
    U.log(Heridos.resumen())
    U.log(Movimiento.resumen())
    U.log(Durabilidad.resumen())
    U.log(Equipo.resumen())
    U.log(Interaccion.resumen())
    U.log(Conexion.resumen())
end)

U.log("Cargado (borrador).")
