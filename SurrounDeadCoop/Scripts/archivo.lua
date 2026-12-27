-- Archivos pequenos de texto junto a las partidas guardadas del juego, a prueba de cortes.
--
-- Cada uno acaba con la suma de lo que contiene: uno a medias se nota y no se usa. Se escribe
-- aparte y luego se cambia por el bueno, que queda como ".bak".
local Archivo = {}

local VERSION = 1
Archivo.CARPETA = (os.getenv("LOCALAPPDATA") or ".") .. "/SurrounDead/Saved/"
Archivo.abrir, Archivo.renombrar, Archivo.borrar = io.open, os.rename, os.remove -- aparte, para las pruebas
Archivo.fecha = os.time

function Archivo.suma(t)
    local h = 5381
    for i = 1, #t do h = (h * 33 + t:byte(i)) % 4294967296 end
    return string.format("%.0f", h)
end

function Archivo.hay(ruta)
    local f = Archivo.abrir(ruta, "rb")
    if f then f:close() end
    return f ~= nil
end

-- Lo que hay en "nuevo" pasa a estar en "ruta". Si se corta a la mitad queda el ".bak".
function Archivo.cambiar(nuevo, ruta)
    if Archivo.hay(ruta) then
        Archivo.borrar(ruta .. ".bak")
        Archivo.renombrar(ruta, ruta .. ".bak")
    end
    return Archivo.renombrar(nuevo, ruta) == true
end

function Archivo.quitar(ruta)
    Archivo.borrar(ruta)
    Archivo.borrar(ruta .. ".bak")
end

local function aTexto(v)
    if type(v) == "boolean" then return v and "b1" or "b0" end
    if type(v) == "string" then return "s" .. v:gsub("%c", " ") end
    if v ~= v or v == math.huge or v == -math.huge then error("numero imposible") end
    return "n" .. string.format("%.10g", v)
end

local function deTexto(t)
    local tipo, resto = t:sub(1, 1), t:sub(2)
    if tipo == "b" then return resto == "1" end
    if tipo == "n" then return tonumber(resto) end
    return resto
end

local function abrirYLeer(ruta)
    local f = Archivo.abrir(ruta, "rb")
    if not f then return nil end
    local t = f:read("*a") or ""
    f:close()
    local cuerpo, suma = t:match("^(.*\n)fin (%d+)\n$")
    if not cuerpo or Archivo.suma(cuerpo) ~= suma or cuerpo:match("^coop (%d+)\n") ~= tostring(VERSION) then return nil end
    local datos = {}
    for k, v in cuerpo:gmatch("([^=\n]+)=([^\n]*)\n") do datos[k] = deTexto(v) end
    return datos
end

-- nil si no hay ninguno que se pueda leer.
function Archivo.leer(ruta) return abrirYLeer(ruta) or abrirYLeer(ruta .. ".bak") end

-- datos: [clave sin "="] = numero, texto o si/no.
function Archivo.escribir(ruta, datos)
    local lineas = {}
    for k, v in pairs(datos) do lineas[#lineas + 1] = k .. "=" .. aTexto(v) end
    table.sort(lineas)
    local cuerpo = "coop " .. VERSION .. "\n" .. table.concat(lineas, "\n") .. "\n"
    local f = Archivo.abrir(ruta .. ".tmp", "wb")
    if not f then return false end
    f:write(cuerpo .. "fin " .. Archivo.suma(cuerpo) .. "\n")
    f:close()
    if not abrirYLeer(ruta .. ".tmp") then return false end -- disco lleno
    return Archivo.cambiar(ruta .. ".tmp", ruta)
end

return Archivo
