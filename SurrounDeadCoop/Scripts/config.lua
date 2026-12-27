-- Ajustes del mod. Lo unico que hace falta tocar para afinarlo.
local Config = {
    REPLICAR_OBJETOS = true,
    MUERTE_ZOMBI     = true,
    ASPECTO_ZOMBI    = true, -- mismo zombi en las dos PCs
    ATAQUES_ZOMBI    = true, -- el invitado ve sus ataques y golpes
    ASPECTO_JUGADOR  = true, -- misma ropa, cara y pelo de cada jugador en todas las PCs
    CONEXION         = true,
    HERIDOS          = true, -- caer herido en vez de morir; un companero puede reanimar
    PANTALLAS        = true, -- boton Multijugador, panel (F7) y avisos
    LISTA_JUGADORES  = true, -- quien esta en la partida y a que distancia
    VEHICULOS        = true, -- un asiento para cada uno, y el coche se mueve para todos
    GUARDAR_INVITADOS = true, -- recuerda el equipo (en la PC del anfitrion) y el nivel de cada invitado
    MARCA_COMPANERO  = true, -- su nombre sobre la cabeza, tambien tras las paredes

    -- OPCIONAL, el invitado puede escribirlo en el juego: el SteamID64 del anfitrion (17
    -- cifras). En red local, su IP: "192.168.1.20".
    DIRECCION_ANFITRION = "",

    -- SOLO EL ANFITRION: true = jugar por red local con IP, sin los servidores de Steam.
    RED_LOCAL = false,

    -- Pausa entre que el invitado carga el valle y recibe su personaje (milisegundos).
    -- El juego prepara su interfaz a los 2 segundos; antes de eso seria pronto.
    ESPERA_PERSONAJE_MS = 4000,

    -- Cada cuanto revisa el invitado si algun zombi ha muerto (milisegundos).
    REVISION_ZOMBIS_MS = 500,

    -- El anfitrion informa de los zombis que esten a menos de esta distancia del
    -- invitado (centimetros). Mas lejos = mas trafico. El juego deja de enviarlos a 15000.
    DISTANCIA_ZOMBIS = 10000,

    -- Cada cuanto mira el anfitrion si un zombi empieza a atacar (milisegundos). Mas
    -- bajo = el invitado lo ve antes y el anfitrion trabaja mas.
    REVISION_ANIMACION_MS = 100,

    -- Reanimar (manda lo que ponga el anfitrion). Hay que agacharse junto al herido.
    VIDA_AL_REANIMAR   = 0.15, -- parte de la vida total con la que se levanta
    SEGUNDOS_REANIMAR  = 5,
    SEGUNDOS_HERIDO    = 60,   -- si nadie llega antes, muere
    DISTANCIA_REANIMAR = 250,  -- centimetros

    -- true = escribe un aviso por cada objeto y zombi. Solo para depurar.
    REGISTRO_DETALLADO = false,
}

-- Cuantas veces por segundo, como maximo, envia el anfitrion cada objeto.
-- Mas alto = mas fluido y mas trafico. El valor normal de Unreal es 100, que es
-- demasiado con cientos de objetos quietos en el suelo.
--   ruta: ruta completa de la clase, por ejemplo
--         ".../Pickups/Weapons/Firearms/BP_FirearmPickup.BP_FirearmPickup_C"
function Config.FrecuenciaDeRed(ruta)
    if ruta:find("/Pickups/Weapons/", 1, true) then
        return 30 -- armas: se empunan y se mueven con el jugador
    end
    return 5      -- lo demas suele estar quieto
end

-- Donde aparece el invitado respecto al anfitrion, en centimetros. Se llama con
-- intento = 1, 2, 3... mientras el sitio este ocupado. Devolver nil = rendirse.
function Config.DondeAparece(intento)
    local sitios = {
        { X = 200, Y = 0, Z = 50 }, { X = -200, Y = 0, Z = 50 },
        { X = 0, Y = 200, Z = 50 }, { X = 0, Y = -200, Z = 50 },
        { X = 0, Y = 0, Z = 300 },
    }
    return sitios[intento]
end

return Config
