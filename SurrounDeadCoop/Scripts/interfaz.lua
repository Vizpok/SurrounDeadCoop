-- Piezas para dibujar ventanas con lo que trae Unreal y el boton del propio juego.
local U = require("util")

local I = {}

local BOTON = "/Game/UI/Menus/ButtonWidget.ButtonWidget_C"
local CLIC = ":BndEvt__ButtonWidget_Button_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"
local FUENTE = "/Game/UI/Fonts/Montserrat-Bold_Font.Montserrat-Bold_Font"

I.VISIBLE, I.OCULTO, I.SOLO_VER = 0, 1, 3 -- SOLO_VER: se ve, pero los clics la atraviesan
I.BLANCO = { R = 1, G = 1, B = 1, A = 1 }
I.GRIS = { R = 0.55, G = 0.55, B = 0.55, A = 1 }
I.VERDE = { R = 0.35, G = 0.8, B = 0.3, A = 1 }

local acciones = {} -- [nombre del boton] = funcion
local clicsEnganchados = false
local contador = 0

local function buscar(ruta) return U.buscar(ruta) or error("no existe " .. ruta) end

-- Un nombre repetido haria que Unreal sustituyera el objeto anterior: nunca se repite.
local function construir(clase, dentroDe)
    contador = contador + 1
    return StaticConstructObject(buscar("/Script/UMG." .. clase), dentroDe, FName("Coop_" .. contador))
end

function I.mando(gi)
    local m = buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerController(gi, 0)
    return U.valido(m) and m or nil
end

-- Ventana vacia que ocupa la pantalla: { widget, arbol, lienzo }.
function I.ventana(gi, visibilidad)
    local v = { widget = construir("UserWidget", gi) }
    v.arbol = construir("WidgetTree", v.widget)
    v.widget.WidgetTree = v.arbol
    v.lienzo = construir("CanvasPanel", v.arbol)
    v.arbol.RootWidget = v.lienzo
    v.widget:SetVisibility(visibilidad)
    return v
end

function I.enPantalla(v) return v ~= nil and U.valido(v.widget) and v.widget:IsInViewport() end

function I.cerrar(v)
    if I.enPantalla(v) then v.widget:RemoveFromParent() end
end

-- Coloca una pieza en el lienzo. (x, y): 0 = izquierda o arriba, 1 = derecha o abajo.
function I.colocar(v, pieza, x, y, dx, dy)
    local h = v.lienzo:AddChildToCanvas(pieza)
    h:SetAnchors({ Minimum = { X = x, Y = y }, Maximum = { X = x, Y = y } })
    h:SetAlignment({ X = x, Y = y })
    h:SetPosition({ X = dx or 0, Y = dy or 0 })
    h:SetAutoSize(true)
    return h
end

function I.fondoCompleto(v, opacidad)
    local b = construir("Border", v.arbol)
    b:SetBrushColor({ R = 0, G = 0, B = 0, A = opacidad })
    local h = v.lienzo:AddChildToCanvas(b)
    h:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
    h:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
end

-- Recuadro oscuro con una lista vertical dentro: devuelve el recuadro y la lista.
function I.recuadro(v, margen, opacidad)
    local b, lista = construir("Border", v.arbol), construir("VerticalBox", v.arbol)
    b:SetBrushColor({ R = 0.01, G = 0.01, B = 0.01, A = opacidad })
    b:SetPadding({ Left = margen, Top = margen, Right = margen, Bottom = margen })
    b:SetContent(lista)
    return b, lista
end

function I.apilar(lista, pieza, arriba)
    local h = lista:AddChildToVerticalBox(pieza)
    h:SetPadding({ Left = 0, Top = arriba or 0, Right = 0, Bottom = 0 })
    return h
end

function I.texto(v, contenido, tam, color)
    local t = construir("TextBlock", v.arbol)
    local fuente = U.buscar(FUENTE)
    if fuente then t.Font.FontObject = fuente end
    t.Font.Size = tam
    t:SetColorAndOpacity({ SpecifiedColor = color or I.BLANCO, ColorUseRule = 0 })
    t:SetText(FText(contenido))
    return t
end

function I.escribir(texto, contenido) texto:SetText(FText(contenido)) end

function I.caja(v, contenido, pista, soloLectura)
    local c = construir("EditableTextBox", v.arbol)
    c.WidgetStyle.TextStyle.Font.Size = 18
    c.SelectAllTextWhenFocused = true
    local oscuro = { R = 0.01, G = 0.01, B = 0.01, A = 1 }
    c.WidgetStyle.ReadOnlyForegroundColor.SpecifiedColor = oscuro
    c:SetForegroundColor(oscuro)
    c:SetHintText(FText(pista or ""))
    c:SetText(FText(contenido or ""))
    if soloLectura then c:SetIsReadOnly(true) end
    return c
end

function I.leer(caja) return caja:GetText():ToString() end

local function engancharClics()
    if clicsEnganchados then return end
    RegisterHook(BOTON .. CLIC, function(contexto)
        U.intentar("clic", function()
            local accion = acciones[contexto:get():GetFullName()]
            if not accion then return end -- un boton del propio juego
            local ok, err = pcall(accion)
            if not ok then U.aviso("FALLO del boton: %s", tostring(err)) end
        end)
    end)
    clicsEnganchados = true
end

function I.boton(gi, contenido, tam, accion)
    local clase = U.buscar(BOTON)
    if not clase then
        LoadAsset((BOTON:gsub("%..*", "")))
        clase = buscar(BOTON)
    end
    engancharClics()
    local b = buscar("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(gi, clase, I.mando(gi))
    if not U.valido(b) then error("no se pudo crear el boton") end
    b.Text = FText(contenido)
    b.TextSize = tam
    b:PreConstruct(false) -- el juego aplica aqui el texto y el tamano
    acciones[b:GetFullName()] = accion
    return b
end

-- Mete un boton en la lista del menu principal, detras de "Modes" y con su mismo aspecto.
-- Unreal solo deja anadir al final: se quitan los que van detras y se vuelven a poner.
function I.botonDeMenu(gi, menu, contenido, accion)
    local modelo, lista = menu.GameModes, menu.GameModes.Slot.Parent
    local b = I.boton(gi, contenido, menu.GameModesText.Font.Size, accion)
    local t = menu.GameModesText.Slot
    b.Button:SetStyle(modelo.WidgetStyle)
    b.ButtonText.Slot:SetPadding({ Left = t.Padding.Left, Top = t.Padding.Top, Right = t.Padding.Right, Bottom = t.Padding.Bottom })
    b.ButtonText.Slot:SetHorizontalAlignment(t.HorizontalAlignment)
    b.ButtonText.Slot:SetVerticalAlignment(t.VerticalAlignment)

    local function copiarHueco(pieza)
        local h = pieza.Slot
        return { pieza = pieza, alto = h.Size.Value, regla = h.Size.SizeRule, h = h.HorizontalAlignment, v = h.VerticalAlignment,
            margen = { Left = h.Padding.Left, Top = h.Padding.Top, Right = h.Padding.Right, Bottom = h.Padding.Bottom } }
    end
    local detras, total = {}, lista:GetChildrenCount()
    for i = 0, total - 1 do
        local pieza = lista:GetChildAt(i)
        if #detras > 0 or pieza:GetFullName() == modelo:GetFullName() then detras[#detras + 1] = copiarHueco(pieza) end
    end
    local hueco = table.remove(detras, 1) -- el de "Modes": se queda donde esta
    if not hueco then error("no se encuentra Modes en el menu") end
    local espacio = construir("Spacer", menu.WidgetTree)
    espacio:SetSize({ X = 1, Y = 5 })
    for _, d in ipairs(detras) do lista:RemoveChild(d.pieza) end
    local nuevo = copiarHueco(modelo)
    nuevo.pieza = b
    table.insert(detras, 1, nuevo)
    lista:AddChildToVerticalBox(espacio)
    for _, d in ipairs(detras) do
        local h = lista:AddChildToVerticalBox(d.pieza)
        h:SetPadding(d.margen)
        h:SetSize({ Value = d.alto, SizeRule = d.regla })
        h:SetHorizontalAlignment(d.h)
        h:SetVerticalAlignment(d.v)
    end
    return b
end

function I.olvidarBotones() acciones = {} end

return I
