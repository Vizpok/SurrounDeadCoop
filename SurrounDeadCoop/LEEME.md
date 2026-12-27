# SurrounDeadCoop (borrador)

Mod de Lua para UE4SS. **El 25/12/2026 se jugó de verdad con tres personas:** Steam conecta y se puede jugar juntos. Esta versión corrige los fallos que salieron ahí. Los arreglos han pasado las pruebas del simulador, pero **todavía no se han comprobado dentro del juego**.

## Cómo se juega
Todos necesitan el juego, Steam abierto, la misma versión y este mod. **Antes, copia de las partidas guardadas en cada PC.**

1. **Anfitrión:** menú principal, **Multijugador**, **Crear partida**. Sale la **sala de espera** con su código.
2. **Anfitrión:** pasa el código a los demás.
3. **Invitados:** **Multijugador**, pegan el código y pulsan **Unirse**. Entran en la sala y esperan. Se puede entrar también más tarde.
4. **Anfitrión:** cuando estén todos, **Empezar**, y entra con New o Load. Los demás aparecen a su lado sin hacer nada.
5. **Para terminar:** el invitado, F7 y **Salir de la partida**. Si el anfitrión vuelve al menú con el invitado dentro, la partida se cierra para todos.

En red local, sin los servidores de Steam: `RED_LOCAL = true` en el anfitrión y su IP en lugar del código.

| Tecla | Qué hace |
|---|---|
| F7 | Abrir o cerrar el panel |
| G | Dentro de un coche: cambiar de asiento |
| Ctrl+F8 | Resumen en `UE4SS.log` |
| Ctrl+F9, Ctrl+F10, Ctrl+F11 | Lo mismo que los botones de crear, unirse y dar personaje |

## Pantallas
- **Botón "Multijugador"** en el menú principal, con el estilo del juego.
- **Panel:** código propio, crear, unirse, cancelar, cerrar y salir. Recuerda el último código usado (`ultimo_codigo.txt`, en la carpeta del mod).
- **Sala de espera:** quién está y si ha terminado de cargar. Al invitado se le quita sola cuando recibe su personaje.
- **Pantalla de muerte propia**, solo para quien muere. Sustituye a la del juego, cuyo botón borra los personajes de todos.
- **Avisos** arriba, en el centro: partida abierta, no se pudo conectar, el otro ha muerto, conexión perdida...
- **Lista** a la derecha: nombre del compañero, distancia (o si ha muerto) y ping.
- **Marca** con su nombre, distancia y ping sobre el personaje. El ping es el de cada uno con el anfitrión; al lado del nombre del anfitrión, cada invitado ve el suyo.

Se quitan con `PANTALLAS`, `LISTA_JUGADORES` y `MARCA_COMPANERO` en `Scripts/config.lua`. En partida individual solo aparece el botón del menú.

## Qué hace
- **Conexión:** abre la partida a otro jugador, lleva al invitado directo al valle y le da personaje. El juego solo sabe hacerlo con el primer jugador.
- **Controlador de red:** el juego lo configura con un nombre que Unreal 5.6 no encuentra, y por eso no podía abrir partidas. El mod lo corrige en memoria.
- **Partidas guardadas:** el invitado usa una ranura aparte (`CoopInvitado`) y no carga la suya. En el anfitrión, el personaje del invitado se marca para no guardarse.
- **Equipo de los invitados:** la PC del anfitrión copia lo que lleva cada invitado cada 30 segundos, cuando se va y cuando el anfitrión vuelve al menú o cierra. Al volver a entrar en la misma partida se le devuelve lo último que llevaba, aunque el anfitrión saliera sin guardar. Por eso, si el anfitrión carga una partida más antigua, algún objeto puede salir repetido. Si el invitado muere, sus cosas quedan en el suelo como siempre. Las copias van aparte (`Coop_...sav`) y no tocan la partida del anfitrión. Se quita con `GUARDAR_INVITADOS = false`.
- **Nivel y habilidades de los invitados:** se guardan en la PC de cada invitado, por separado para cada anfitrión. Se recuperan unos segundos después de aparecer. Su partida individual no se toca.
- **Muertes:** el juego da por hecho que quien muere es siempre el primer jugador. El mod devuelve al anfitrión su control, sus habilidades y sus estadísticas, y crea el personaje nuevo directamente para quien lo pidió.
- **Caer herido:** con alguien en pie, un golpe mortal no mata: el jugador se sienta en el suelo, no recibe daño y los zombis lo dejan. Si un compañero se **agacha a su lado 5 segundos**, se levanta con el 15 % de la vida. Si nadie llega en 60 segundos, muere. Dentro de un coche, o si cae el último en pie, se muere como siempre. Se ajusta en `config.lua`; manda lo que ponga el anfitrión.
- **Aspecto de los jugadores:** el anfitrión cuenta a los demás qué cuerpo, ropa, cara y pelo lleva cada uno, y lo repite cada pocos segundos.
- **Movimiento:** los personajes tienen prioridad en la red y el anfitrión acepta la posición que dice cada invitado. Entre desconocidos permitiría hacer trampas.
- **Tirones de los invitados:** el juego enviaba la posición de cada personaje por dos caminos. Uno de ellos devolvía al invitado al sitio donde estaba un momento antes, varias veces por segundo. El anfitrión ya solo usa el bueno.
- **Cámara:** cuando otro apuntaba con un arma, a los invitados se les balanceaba la vista. Ya no.
- **Movimiento sin saltos:** cada invitado cuenta su velocidad real al anfitrión. Antes, si el anfitrión creía otra, recolocaba al personaje de golpe en cada paso. Además el juego devuelve a cada invitado sus propios cambios de velocidad con un ping de retraso; el mod descarta esos ecos.
- **Ritmo real:** aunque las dos PCs digan la misma velocidad, un invitado puede avanzar a otra, y entonces se le veía ir a tirones: adelante y atrás en cada aviso. El anfitrión mide cuánto avanza de verdad y calcula con eso.
- **Estado de cada invitado:** su PC cuenta cada 10 segundos sus imágenes por segundo, si va frenado y su versión del mod. Se apunta en `UE4SS.log` cada minuto, y sale un aviso si las versiones no coinciden.
- **Menos retraso:** Unreal juntaba los envíos en tandas, unas 30 por segundo, y cada personaje esperaba su turno. Ahora sale todo en cuanto está listo. A cambio, los zombis se mandan 40 veces por segundo de cerca y 20 de lejos, y los contenedores 5: el juego pedía 100 para todos.
- **Resistencia:** el invitado conoce la suya, así que ya no echa a correr cuando está agotado para que el anfitrión lo frene.
- **Armas de los invitados:** el daño y demás datos salen de su arma y no de la que lleva el anfitrión. También las pilas, la visión nocturna y las granadas, que lanza el anfitrión por ellos.
- **Lo que gana y gasta un invitado:** el juego se lo daba al anfitrión, o creaba una copia falsa. Ahora se lo pide al anfitrión, que lo pone en la mochila correcta: madera, piedra, agua, muebles recogidos, ganzúas y reparaciones.
- **Puertas con cerradura, tarjeta o teclado, hangar y búnker:** el juego solo las abría en algunas PCs. El anfitrión guarda cómo está cada una y se lo cuenta a todos, también a los que llegan tarde. A un invitado los teclados numéricos se le abren sin código, porque en su PC el número es otro.
- **Experiencia:** los zombis que mata un invitado le dan experiencia a él.
- **Construir:** el invitado puede colocar piezas y se le gastan.
- **Mover muebles:** el juego abría el modo de mover siempre al anfitrión, lo pidiera quien lo pidiera. Ahora le sale solo a quien lo pide, y los demás ven el mueble en su sitio nuevo.
- **Vehículos:** el juego sentaba a todos en el sitio del conductor. Los cuerpos chocaban, el coche salía volando y las dos PCs creían conducir. Ahora quien sube primero conduce, el segundo va de copiloto y otros dos detrás. Un pasajero no puede mover el coche. Con la tecla **G** se pasa al siguiente asiento libre, también al del conductor si está vacío.
- **Coches que conducen los invitados:** su PC cuenta por dónde va y el anfitrión lleva el coche por el mismo camino, así que lo ven moverse todos.
- **Coches fantasma:** la PC de cada invitado creaba coches al azar que nadie más veía. Al subirse a uno, los demás lo veían sentado en el aire. El mod los quita. 
- **Gasolina, reparación y compra de coches:** valen las del anfitrión. Si un invitado conduce, echa un bidón o repara, cuenta para todos. Si compra un coche al vendedor, se le cobra y aparece para todos (el juego le enseña un instante "Not enough money"; después sale el aviso bueno).
- **Salud:** las hemorragias de los invitados se paran solas y las medicinas les hacen efecto.
- **Agua y mapa:** el invitado nada, ve su oxígeno y puede abrir el mapa.
- **"Suicidarse":** se esconde en el menú de pausa del anfitrión mientras haya invitados, porque borra los personajes de todos.
- **Durabilidad:** en la PC de un invitado el juego no encontraba la de sus objetos y los daba por rotos ("Item durability too low"). El mod la lee de su inventario. La de lo que se lleva equipado, como el cuchillo inicial, solo la conoce el anfitrión: en ese caso el mod deja usarlo.
- **Equipo puesto:** al ponerse una mochila o un arma, el juego le quita el choque solo en la PC del anfitrión, y el invitado tropezaba con la suya. El mod se lo quita también ahí.
- **Texto pegado:** si un objeto desaparece mientras se le mira, el juego deja su aviso ("Interact") en pantalla. El mod lo quita.
- **Sin cámara lenta en cooperativo:** el inventario y la pantalla de muerte frenaban la partida de todos.
- **Vallas:** al saltar, el juego solo encoge el cuerpo en la PC de quien salta, y en la del anfitrión chocaba. El mod lo encoge también ahí.
- **Objetos:** activa la replicación en las dos clases base de los objetos recogibles, de las que heredan las 704. Incluye las armas, así que sus funciones `SERVER_*` deberían poder viajar.
- **Muerte del zombi:** en la PC del invitado hace la parte visual de `Death()`: caída, colisiones, sonido y animación. No da experiencia ni logros.
- **Botín de los zombis:** al morir, el juego deja al zombi sin posición y Unreal borraba su cadáver de la PC del invitado a los 5 segundos. El mod lo mantiene mientras haya un invitado cerca y lo coloca donde lo ve el anfitrión. Vale también para los jefes.
- **Zombis iguales:** el anfitrión cuenta al invitado la malla, el material, el tamaño y el tipo (reptador, velocista, gritón...) de cada zombi cercano. Lo repite cada pocos segundos, así que un envío perdido se corrige solo.
- **Ataques a la vista:** el invitado ve los ataques, empujones y golpes recibidos de zombis y jefes. El daño lo decide solo el anfitrión: en la PC del invitado se anula el golpe que va dentro de la animación. Si no se pudiera anular, el mod no muestra la animación y avisa en el registro.

## Qué no hace
- Los invitados no conservan la salud, el hambre, el sitio donde estaban, las misiones ni la barra rápida. Si la PC del anfitrión se apaga de golpe, pueden perder hasta 30 segundos de equipo.
- Las armas de los invitados no se desgastan al usarlas, y sus pilas no se gastan en la pantalla.
- Los demás invitados no ven volar las granadas que lanza otro. El efecto sí es el mismo para todos.
- Los invitados no pueden cambiar el nombre de un contenedor, recogerlo con cosas dentro ni dormir en una cama.
- Los jefes, animales y bandidos no dan experiencia a los invitados.
- Con ping alto, agacharse y atacar empiezan con un pequeño retraso.
- **Vehículos:** la bocina, las luces y el ruido del motor van por separado en cada PC. Solo el anfitrión puede remolcar otro coche. Solo hay una postura sentada: es la única animación que trae el juego.
- No hay lista de partidas ni invitación por Steam: se entra con el código. Solo está pensado para el valle.
- No sincroniza los animales, los golpes cuerpo a cuerpo de los jugadores ni los contenedores ya saqueados.
- En los zombis quedan diferencias: el blindaje de algunos perros, el nombre que sale al mirarlos ("Shambler" de más), el fuego y la explosión del granadero.
- El cadáver puede quedar en una postura distinta en cada PC, o hasta metro y medio más allá.

## Archivos
| Archivo | Para qué |
|---|---|
| `Scripts/config.lua` | Ajustes. Pantallas, `VEHICULOS` (asientos y coches de todos), `DondeAparece` (sitio del invitado) y `FrecuenciaDeRed` (tráfico por objeto) |
| `Scripts/conexion.lua` | Crear partida, unirse y personaje del invitado |
| `Scripts/pantallas.lua` | Botón del menú, sala de espera, pantalla de muerte, panel, avisos, lista y marca |
| `Scripts/interfaz.lua` | Piezas con las que se dibujan las pantallas |
| `Scripts/codigo.lua` | Código propio y último código usado |
| `Scripts/movimiento.lua` | Velocidad de cada invitado, suavizado y tiempo normal |
| `Scripts/ganchos.lua` | Avisos cuando el juego ejecuta una de sus funciones, y acciones con retraso |
| `Scripts/combate.lua` | Datos de las armas, pilas y granadas de los invitados |
| `Scripts/inventario.lua` | Lo que ganan, gastan y reparan los invitados |
| `Scripts/puertas.lua` | Puertas con cerradura y teclados |
| `Scripts/mundo.lua` | Experiencia, construir, mover muebles y camas |
| `Scripts/vehiculos.lua` | Asientos de los coches y coches que conducen los invitados |
| `Scripts/mochilas.lua` | Guarda y devuelve el equipo de los invitados (anfitrión) |
| `Scripts/miprogreso.lua` | Guarda y devuelve el nivel y las habilidades (invitado) |
| `Scripts/archivo.lua` | Archivos pequeños a prueba de cortes |
| `Scripts/estado.lua` | Imágenes por segundo y versión de cada invitado |
| `Scripts/medico.lua` | Hemorragias, medicinas y huesos rotos |
| `Scripts/agua.lua` | Nadar y oxígeno del invitado |
| `Scripts/durabilidad.lua` | Durabilidad de los objetos de los invitados |
| `Scripts/equipo.lua` | Que lo que se lleva puesto no choque |
| `Scripts/interaccion.lua` | Quita el texto que se queda pegado |
| `Scripts/objetos.lua` | Replicación de objetos |
| `Scripts/zombis.lua` | Muerte del zombi |
| `Scripts/zombis_red.lua` | Aspecto, ataques y cadáveres de los zombis |
| `Scripts/jugadores_red.lua` | Aspecto de los jugadores |
| `Scripts/heridos.lua` | Caer herido y reanimar |
| `Scripts/progreso.lua` | Protege las habilidades y estadísticas del anfitrión |
| `Scripts/correo.lua` | Mensajes del anfitrión al invitado, en cola para no cortar la conexión, y peticiones del invitado al anfitrión |
| `Scripts/main.lua` | Une todo y registra los avisos de UE4SS |
| `Scripts/util.lua` | Funciones comunes |

## Cuando se quiera probar
1. En las dos PCs, abrir `SurrounDeadCoop-Instalador.exe` y pulsar **Instalar**. Pone UE4SS 4.0.0 y el mod, y guarda una copia de las partidas. También sirve para quitarlo o actualizarlo: busca la última versión en GitHub y, si no hay internet, usa la que trae.
2. A mano: UE4SS 4.0 o posterior, copiar `SurrounDeadCoop` a su carpeta `Mods` y añadir `SurrounDeadCoop : 1` a `mods.txt`.
3. Abrir una partida individual y buscar en `UE4SS.log` dos líneas "Replicacion activada" y ninguna "FALLO".
4. Con una sola PC: Multijugador, Crear partida, y comprobar que sale "Partida abierta" y que se puede entrar en una partida.
5. Con dos PCs: seguir "Cómo se juega", pulsar Ctrl+F8 en ambas y comparar los resúmenes.

En partida individual el mod no cambia los objetos uno a uno, pero sí deja activada la replicación en las clases base. No debería notarse; aun así, conviene desactivarlo para jugar solo.

## Confirmado en el juego (una PC, como anfitrión)
- UE4SS 4.0.0 arranca con el juego y el mod carga sin fallos.
- Ctrl+F9 abre la partida por Steam. Se puede empezar una partida nueva, caminar y usar el inventario.
- Los objetos y los zombis quedan marcados para enviarse por red.
- Se puede crear un segundo personaje, marcarlo para no guardarse, cambiar el control y devolverlo.
- La muerte visual del zombi se aplica entera, sin errores.
- La limpieza de la interfaz repetida deja solo la buena.
- El botón del menú, el panel y los avisos se ven y responden al ratón, y F7 devuelve el control al juego al cerrarse.
- Un código mal escrito se explica en el panel. Una conexión sin respuesta avisa a los 10 segundos y vuelve al menú. También se puede cancelar.
- Crear partida, jugar, volver al menú con el botón del juego y cerrar la partida, todo seguido y sin errores.
- La lista y la marca, con un personaje de prueba haciendo de compañero.
- En partida individual no se dibuja nada, los objetos no cambian y se puede guardar.

## Lo que hay que confirmar con dos jugadores
- **Que los invitados andan sin tirones.** En `UE4SS.log` del anfitrión, la línea de cada invitado dice "avance real": debe estar cerca del 100 %, con 0 saltos atrás.
- **Que los invitados recuperan su equipo y su nivel.** Salir, volver a entrar y comparar. En el Ctrl+F8 del anfitrión, la línea "equipo de los invitados" cuenta las copias y no debe decir PARADO.
- Que un invitado puede conducir un coche que antes llevaba el anfitrión, y que la tecla G cambia de asiento.
- Que con ping alto los invitados juegan con fluidez, y que la conexión aguanta con una horda cerca.
- Que las puertas quedan igual en todas las PCs, y que una tarjeta se gasta una sola vez.
- Que los invitados reciben la madera, la piedra y el agua, sin repetidos ni copias que desaparecen.
- Que pueden usar ganzúas, granadas, linterna y visión nocturna.
- Que colocan piezas, se les gastan, y suben de experiencia al matar zombis.
- Que nadan sin saltos en la superficie y ven el oxígeno, y que la tecla M abre su mapa.
- En el Ctrl+F8, la línea "avisos del juego" dice cuáles se han puesto. En partida individual debe haber 1 (el de guardar).
- Que la ropa y la cara se ven bien en las otras PCs, también al cambiarse.
- Que los demás se mueven con fluidez en la pantalla del anfitrión. En su Ctrl+F8, "velocidades recibidas" debe tener una por invitado.
- Que los invitados pueden usar armas y herramientas, también el cuchillo inicial. En su Ctrl+F8 deben subir "leidas del inventario" o "supuestas" (lo equipado).
- Que con ping alto el invitado corre sin tirones. En su Ctrl+F8, "ecos descartados" debe subir.
- Que quien lleva mochila no se traba. En el Ctrl+F8 del invitado, "sin choque" debe ser mayor que cero.
- Que los invitados pueden registrar a los zombis muertos pasados 5 segundos. En el Ctrl+F8 del anfitrión, "cadaveres conservados" debe subir.
- Que cada uno ve solo su muerte y reaparece sin afectar a los demás.
- La sala de espera del invitado.
- Caer herido y reanimar, y que la postura en el suelo se ve bien en las otras PCs.
- Que la partida se cierra para los dos cuando el anfitrión vuelve al menú.
- Que el invitado puede moverse, ver su interfaz e interactuar. Hay código del juego que siempre mira al primer jugador.
- **Que marcar al invitado para no guardarse funciona de verdad.** Es la misma llamada que usa el juego, pero depende de un complemento cuyo código no se ha visto.
- Que el aviso `OnRep_IsDead?` salta en el invitado. Si no, la revisión periódica lo cubre.
- **Que los mensajes de zombis llegan.** En el Ctrl+F8 del invitado, "aspectos aplicados" y "animaciones vistas" deben subir.
- **Que el golpe se anula.** "Golpes anulados" debe subir con cada ataque. Si se queda en 0 mientras suben las animaciones, poner `ATAQUES_ZOMBI = false`.
- Que el zombi reptador queda a la altura correcta en el invitado.
- Que se oye el sonido al morir un zombi.
- Que el rendimiento aguanta con cientos de objetos replicados.
- "Sueltos (invitado)" en el resumen debería ser casi 0. Si es alto, el invitado está creando objetos propios.

## Pruebas sin el juego
`py pruebas/ejecutar.py` ejecuta el mod en un simulador, con la DLL de Lua de OBS u otra que se indique. Es LuaJIT (Lua 5.1), y UE4SS usa Lua 5.4. Comprueba la lógica, no el comportamiento real del juego.
