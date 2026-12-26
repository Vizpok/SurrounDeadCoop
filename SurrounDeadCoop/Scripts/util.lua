local Config = require("config")

local U = {}

function U.log(texto, ...)
    if select("#", ...) > 0 then texto = string.format(texto, ...) end
    print("[SurrounDeadCoop] " .. texto .. "\n")
end

-- Lo que interesa al jugador: ademas del registro, sale en pantalla.
function U.aviso(texto, ...)
    if select("#", ...) > 0 then texto = string.format(texto, ...) end
    U.log("%s", texto)
    if U.alAvisar then U.alAvisar(texto) end
end

function U.detalle(...)
    if Config.REGISTRO_DETALLADO then U.log(...) end
end

-- UE4SS puede devolver nil o un objeto "invalido"; hay que descartar los dos.
function U.valido(obj)
    if obj == nil then return false end
    local ok, res = pcall(function() return obj:IsValid() end)
    return ok and res == true
end

-- Un actor borrado sigue pareciendo valido hasta que Unreal limpia la memoria.
function U.existe(actor)
    if not U.valido(actor) then return false end
    local ok, borrado = pcall(function() return actor:IsActorBeingDestroyed() end)
    return not (ok and borrado == true)
end

-- Ejecuta una accion sin que un fallo tumbe el resto. Cada fallo se avisa una vez.
local avisados = {}
function U.intentar(nombre, accion)
    local ok, err = pcall(accion)
    if not ok and not avisados[nombre] then
        avisados[nombre] = true
        U.log("FALLO en '%s': %s", nombre, tostring(err))
    end
    return ok
end

function U.buscar(ruta)
    local ok, obj = pcall(StaticFindObject, ruta)
    if ok and U.valido(obj) then return obj end
    return nil
end

-- "solo", "anfitrion" o "invitado". No sirve HasAuthority(): en la PC del invitado
-- devuelve true para cualquier objeto que no se replique.
function U.modo(contexto)
    local ksl = U.buscar("/Script/Engine.Default__KismetSystemLibrary")
    if not ksl then return nil end
    if ksl:IsStandalone(contexto) then return "solo" end
    if ksl:IsServer(contexto) then return "anfitrion" end
    return "invitado"
end

-- Segundos desde que arranco el juego. Aparte para poder adelantarlo en las pruebas.
U.reloj = os.clock

-- "/Game/.../DA_X.DA_X", sin el nombre de la clase delante.
function U.ruta(objeto) return objeto:GetFullName():match("^%S+ (.+)$") end

U.PERSONAJE = "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C"

function U.esPersonaje(actor)
    local clase = U.buscar(U.PERSONAJE)
    return clase ~= nil and U.existe(actor) and actor:IsA(clase) == true
end

-- El personaje que mueve esta PC.
function U.esMio(actor) return U.esPersonaje(actor) and actor:IsLocallyControlled() == true end

-- En la PC del anfitrion: el personaje de otro jugador. Sin mando (en un vehiculo) no cuenta.
function U.deInvitado(actor)
    return U.esPersonaje(actor) and U.valido(actor.Controller) and not actor.Controller:IsLocalController()
end

function U.distancia(p, q) return math.sqrt((p.X - q.X) ^ 2 + (p.Y - q.Y) ^ 2 + (p.Z - q.Z) ^ 2) end

return U
