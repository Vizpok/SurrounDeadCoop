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

return U
