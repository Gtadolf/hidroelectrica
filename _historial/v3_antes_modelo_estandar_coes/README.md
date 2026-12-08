# Plantilla estándar — Modelo Propio PR-21

Estructura de **referencia y recomendación** de scripting — no un producto
cerrado — para que **cualquier central** organice la evaluación de su
Modelo Propio PR-21 con un único punto de entrada (`main.m`), en vez del
patrón actual de un script monolítico distinto por empresa. Para que la
parte que conecta con Simulink tenga un ejemplo concreto (no solo teoría),
se resolvió contra un modelo real de 3 unidades, aquí llamado **"CentralX"**
a modo de ejemplo (nombre omitido a propósito) — no es la única forma
válida de resolverlo, ver la sección
["Qué es genérico y qué es ejemplo"](#qué-es-genérico-y-qué-es-ejemplo).

## Formato oficial de entrada/salida (COES)

Contrastado contra `references/Plantilla_Informe de Sustento.docx` (la
plantilla oficial del informe que las empresas entregan a COES para
sustentar su Modelo Propio):

- **Entrada**: `Libro_RPF_ddmm_periodo.csv` (ej. `Libro_RPF_0703_1.csv`) —
  coincide con lo que ya implementa `cargar_libro_rpf`. El documento
  aclara que el modelo **debería** usar únicamente Potencia de Referencia
  y Frecuencia como entradas; si necesita señales adicionales (como las
  que puede requerir el `InitFcn` de un modelo, ver más abajo) la empresa
  debe documentarlas explícitamente en su informe — no es algo que se
  pueda asumir como "normal".
- **Salida oficial**: un archivo **`.mat` con dos columnas — tiempo (s) y
  potencia de salida del modelo** — no la tabla CSV de 17 columnas que
  tenía esta plantilla al principio (esa era una copia de un formato
  interno de trabajo, no el entregable real). Ya corregido: ver
  `guardar_salida_mat`.
- **Pruebas 1-6 del informe** = exactamente el flujo que ya tiene
  `main.m`: Pruebas 1/2/3 (Modelo Propio vs. Estándar, por R²) son las
  ventanas que cumplen Filtro 1/2/3 — el mismo concepto que evalúa
  `validar_unidades`/`validador/diagnostico_filtros.py`. Pruebas 4/5/6
  (vs. Modelo Homologado, si aplica) son la prueba de escalón — el
  `modoTest=2` / `evaluar_escalon` de esta plantilla.

> ⚠️ **Validada con GNU Octave 11.3 y con una corrida real contra un `.slx`
> de 3 unidades en MATLAB Online.** `utils.m`, `config_modelo.m` y `main.m`
> parsean y corren sin errores en Octave (incluida la parte de
> `cargar_libro_rpf` que no depende de `readmatrix`, probada por separado
> con datos reales — coincide exactamente con los valores esperados).
> Correcciones que salieron de probarla:
> - `readmatrix` (usado en `cargar_libro_rpf`) no existe en Octave —
>   sí es estándar en MATLAB desde R2019a, así que no afecta el uso real.
> - Bug de diseño corregido: `preparar_entradas` con `modoTest=2` necesita
>   el `P0` calculado en la llamada previa con `modoTest=1` (el script
>   original lo lograba por variables de workspace compartidas de forma
>   implícita); ahora se pasa explícitamente vía `'P0Referencia'`.
> - **Hallazgo real, solo visible corriendo contra el `.slx`**: el propio
>   modelo trae un callback `InitFcn` (Model Properties → Callbacks,
>   invisible desde los `.m`) que espera que ya existan en el workspace
>   ciertas variables antes de simular. `preparar_entradas` ahora expone
>   ejemplos de ese tipo de variables (ver función privada
>   `codigo_config_unidades`) — **con nombres ilustrativos, no los reales
>   del modelo probado** (ver nota de confidencialidad abajo). Cualquier
>   otra central puede tener un `InitFcn` que espere variables
>   completamente distintas (o ninguna); hay que revisar Model
>   Properties → Callbacks → InitFcn de cada `.slx` nuevo antes de
>   adaptar la plantilla.
>
> Pendiente de confirmar en MATLAB real: `evaluar_pr21`/`evaluar_escalon`
> (dependen de las señales de salida del `.slx`, aún no probadas con los
> nombres ilustrativos actuales) y una corrida completa exitosa end-to-end.
>
> **Confidencialidad**: los nombres de señal, la codificación de
> configuración de unidades, y las constantes (`TESC`, `TA`, la constante
> de la fórmula de INC) que aparecen en la sección "Ejemplo" de `utils.m`
> son **ilustrativos** — se cambiaron deliberadamente de los del modelo
> real contra el que se validó el patrón, porque esta plantilla se
> comparte con distintas empresas y no corresponde exponer la
> implementación específica de ninguna de ellas.
>
> El formato de salida (`.mat` con tiempo+potencia, vía `guardar_salida_mat`)
> se agregó después de revisar `references/Plantilla_Informe de Sustento.docx`
> — probado en Octave (escribe y relee correctamente), pero aún no
> confirmado end-to-end contra una corrida real en MATLAB.

## Estructura

```
plantilla_pr21/
  main.m                 ← único punto de entrada, ejecutar con `main`
  config_modelo.m         ← único archivo a editar por central (rutas, RA,
                             Pmin/Pmax por unidad, nombre del .slx)
  utils.m                  ← TODAS las funciones auxiliares, en un solo archivo
  datos_CentralX/            ← CSV "Libro_RPF_*.csv" a evaluar (trae 2 archivos
                                 sintéticos de ejemplo — códigos de equipo
                                 701/702/703 inventados, sin relación a ninguna
                                 central real — para poder probar las funciones
                                 GENERALES de utils.m sin depender de un .slx
                                 real; reemplázalos por los de tu central)
  resultados/                 ← {archivo}.mat por caso (formato oficial COES),
                                 Resultados_Evaluacion_PR21.csv (resumen interno) + log
  _historial/                   ← versiones anteriores (v1 y el empaquetado original),
                                   archivadas solo como referencia histórica — no partir
                                   de ahí para un modelo nuevo
```

> Esta es la **única** copia vigente de la plantilla. Versiones anteriores
> quedaron archivadas en `_historial/` (no se borraron porque incluían
> correcciones/aprendizajes documentados en commits previos); de ahora en
> adelante, una revisión nueva de la plantilla se versiona con un commit
> (o tag) de git sobre esta misma carpeta, no duplicando la carpeta entera.

Solo **3 archivos** (más las carpetas de datos/salida). Antes había un
archivo por función (`src/cargar_libro_rpf.m`, `src/validar_unidades.m`,
...); se consolidó todo en `utils.m` porque no toda empresa/central va a
necesitar exactamente las mismas funciones — así cada una tiene un único
archivo de lógica para adaptar, sin tener que decidir en qué archivo va
cada función nueva o cuál borrar.

## Por qué un `utils.m` con `struct` de function handles

MATLAB solo permite **una función "pública"** por archivo `.m` — las demás
funciones definidas en ese archivo quedan privadas a él. Para poder llamar
varias funciones desde `main.m` estando todas en un solo `utils.m`, se usa
el patrón estándar de devolver un `struct` de *function handles*:

```matlab
% utils.m
function u = utils()
    u.cargar_libro_rpf = @cargar_libro_rpf;
    u.validar_unidades = @validar_unidades;
    ...
end

function datos = cargar_libro_rpf(rutaCsv)
    ...
end
```

```matlab
% main.m
u = utils();
datos = u.cargar_libro_rpf(archivo);
estado = u.validar_unidades(datos, cfg);
```

Para adaptar `utils.m` a otra central: se edita el cuerpo de las funciones
de la sección 2 (ver abajo), y se agregan/quitan entradas del `struct` en
`utils()` según qué funciones termine necesitando esa central — sin tocar
`main.m`.

## Qué es genérico y qué es ejemplo

`utils.m` está dividido en dos secciones con banners bien visibles:

**1) Generales — usar tal cual para cualquier central.** No dependen de
ningún `.slx`, solo del formato "Libro_RPF" (que define COES por igual
para todos) y de los umbrales normativos de los filtros (también fijados
por COES, no por cada empresa):

| Función | Qué hace |
|---|---|
| `cargar_libro_rpf` | Lee un CSV "Libro_RPF" → struct con P, F, códigos, tipo original, columnas auxiliares (URS) |
| `validar_unidades` | Replica `validador/diagnostico_filtros.py` — chequeo previo a simular |
| `guardar_salida_mat` | Escribe el `.mat` de salida en el formato oficial (tiempo + potencia) |
| `fila_no_operativo` | Fila de resumen interno cuando Filtro=5 (central no operativa) — ver tabla de Filtro abajo |
| `fila_filtro_no_evaluable` | Fila de resumen interno cuando Filtro=4 (CDA no encontró periodo evaluable) — ver tabla de Filtro abajo |
| `fila_error_modelo` | Fila de resumen interno cuando la caja negra lanza un error (`Filtro=6`) — ver ["Dónde termina la caja negra"](#dónde-termina-la-caja-negra-y-por-qué-importa) |
| `construir_fila` | Fila de resumen interno de una corrida completa |
| `exportar_resultados` | Escribe el CSV de resumen interno (insumo para el Informe de Sustento) |

**2) Ejemplo — reescribir según el `.slx` de tu central.** Esto SÍ está
escrito para un modelo real de 3 unidades ("CentralX"); sirve como
referencia concreta de cómo resolver el problema, no como algo reutilizable
sin cambios:

| Función | Reemplaza | Qué hace |
|---|---|---|
| `preparar_entradas` | script original de inicialización | Expone al workspace las señales "From Workspace" y las variables que pide el `InitFcn` del `.slx` |
| `evaluar_pr21` | script original de evaluación (mitad 1) | Calcula R² entre potencia simulada y real |
| `evaluar_escalon` | script original de evaluación (mitad 2) | Calcula RPNS e INC (prueba de escalón) |

> **Nota técnica — nombrar bien las señales de salida para `simOut.get(...)`**:
> `obtener_senal` (usada por `evaluar_pr21`/`evaluar_escalon`) depende de que
> `simOut.get('NombreSenal')` encuentre la señal. Probado en MATLAB Online:
> **renombrar el bloque `Outport` NO le pone ese nombre a la señal** dentro del
> `Dataset` de `simOut` (queda con `Name` vacío, solo cambia el `BlockPath`) —
> hay que nombrar explícitamente la **señal** (la línea que llega al puerto,
> vía "Signal Properties" → "Signal name", con logging habilitado), no solo el
> bloque. Si tu `.slx` no hace esto, `obtener_senal` va a fallar con
> `Unrecognized function or variable` aunque el bloque de salida se llame
> correctamente — revísalo antes de dar por buena esa parte.

## Qué significa el Filtro del CDA (B2) y qué debe imprimir la plantilla

Cada `Libro_RPF` trae, en la fila `Filtro/Hora` (la segunda columna del
primer equipo — ej. celda B2 en Excel), un código que el CDA ya asignó
**antes** de que la plantilla evalúe nada. `cargar_libro_rpf` lo expone
como `datos.tipoOriginal(1)`. Esto define, por regla de negocio, qué debe
imprimir la plantilla — **no es opcional ni depende de la central**:

| Filtro (B2) | Significado | Se simula? | Salida esperada |
|---|---|---|---|
| 1, 2 o 3 | Periodo evaluable, y la prueba de correlación (R²) **supera** `cfg.umbralR2` | Sí | `RPNS`/`INC` reales de `evaluar_escalon` |
| 1, 2 o 3 | Periodo evaluable, pero R² **no supera** `cfg.umbralR2` | Solo prueba 1 | `RPNS=100`, `INC=1` (el escalón se considera cumplido por defecto — ver el guard en `construir_fila`) |
| 4 | El CDA **no encontró** periodo evaluable (los datos de P/F vienen en `0`, no es una medición real) | No | `RPNS=0`, `INC=0` (ver `fila_filtro_no_evaluable`) |
| 5 | **Sí** hubo periodo evaluable, pero la central no operó (P=0 real) | No | `RPNS=-1000`, `INC=-1000` (ver `fila_no_operativo`) |
| 6 *(interno, no viene del CDA)* | La caja negra de tu modelo lanzó un error al intentar simular | Se intentó y falló | Ver ["Dónde termina la caja negra"](#dónde-termina-la-caja-negra-y-por-qué-importa) |

**Por qué Filtro 4 y 5 no se pueden distinguir solo con los datos**: ambos
casos traen P/F en `0` — la diferencia está únicamente en el valor de B2,
no en los datos numéricos. Por eso `main.m` lee `tipoFiltro` explícitamente
en vez de confiar solo en `estado.operativo` (que solo detecta "toda la
potencia es 0", sin poder distinguir *por qué*).

## Centrales con Unidad de Regulación Secundaria (URS)

Si tu central tiene una Unidad de Regulación Secundaria (URS, AGC), el
Libro_RPF que te entrega el CDA trae columnas adicionales **después**
de las `2*nEquipos` columnas estándar de P/F — un par por unidad:
`[Consigna_MW, StatusAGC]`, donde `StatusAGC` es `1` si esa unidad
estuvo regulando en secundaria en ese instante, `0` si no.
`cargar_libro_rpf` ya las expone sin interpretar en `datos.auxiliares`
(columnas impares = consigna MW, columnas pares = status AGC) — no
necesitas tocar esa función.

**Checklist para marcar tu central como URS:**

1. En `config_modelo.m`, pon `cfg.esURS = true;`.
2. No necesitas tocar `preparar_entradas`/`evaluar_pr21`/`evaluar_escalon`
   (la caja negra) para esto — el status AGC **no** se le pasa al modelo,
   solo se lee del CSV para decidir el formato de salida (igual que ya
   hace `references/10_C.H. Cerro del Aguila/utils.m` con sus columnas
   SP/AGC, aunque esa central no usa el AGC para nada en la salida).
3. Con `cfg.esURS = true`, `construir_fila` cambia automáticamente:
   - El valor que normalmente se imprime en `Pref` se imprime en
     `BasePoint` en su lugar; `Pref` queda en `-1000`.
   - `Cond_AGC` = `1` solo si el equipo(1) estuvo con `StatusAGC=1`
     durante **toda** la ventana evaluada (la misma ventana que usa la
     prueba de correlación, `cfg.filtros(tipoFiltro).ventana`); `0` si
     no reguló todo ese tiempo; `-1000` si no hay columnas auxiliares o
     el archivo no tiene Filtro 1/2/3 (no hay ventana que evaluar).

**Qué NO cambia para los casos Filtro 4/5/6**: en `fila_filtro_no_evaluable`,
`fila_no_operativo` y `fila_error_modelo` no hubo una evaluación real que
reportar, así que `BasePoint`/`Cond_AGC` siguen en `-1000` sin importar si
la central es URS o no — el ruteo Pref→BasePoint solo aplica cuando sí se
completó la prueba de correlación.

## Dónde termina la "caja negra" (y por qué importa)

Regla operativa de COES, confirmada en reunión (ver
[docs/reuniones](../docs/reuniones)): el Modelo Propio en sí — lo que hay
dentro de tu `.slx`/`preparar_entradas`/`evaluar_pr21`/`evaluar_escalon`,
la "caja negra" — es responsabilidad **exclusiva** de tu central. COES no
lo modifica nunca. Todo lo que viene **después** de esas funciones (cómo se
calcula el incumplimiento final, qué valor se imprime en qué columna, las
gráficas) es responsabilidad de **COES**, y se corrige del lado de COES sin
necesidad de rechazar tu modelo — **excepto** cuando esa lógica de
formato/impresión queda **mezclada dentro** de tu caja negra, en cuyo caso
COES no puede tocarla sin modificar tu modelo aprobado, y la corrección
pasa a ser tu responsabilidad.

**Caso real que motivó esta regla**: un modelo imprimía siempre la columna
"Setpoint promedio" como referencia, incluso en periodos donde la unidad sí
dio RCF (debía imprimir "Potencia de Referencia" en ese caso) — porque esa
decisión de qué imprimir estaba hardcodeada dentro de la función que define
el modelo, sin una señal explícita de si hubo RCF o no. Esto generó una
contradicción: el archivo de entrada decía que sí hubo RCF en ese periodo,
pero la salida del modelo no lo reflejaba — con riesgo de que el sistema
aguas abajo (KUMPLIY) interprete mal si la central estuvo regulando o no.

**Qué hacer en tu plantilla**: si tu modelo necesita indicar si hubo RCF
(regulación primaria de frecuencia) o no durante la ventana evaluada,
expón eso como un campo explícito de tu struct de salida (p. ej.
`metricas.dioRCF = true/false`) desde `evaluar_pr21`/`evaluar_escalon` —
**no** decidas ahí mismo qué columna imprimir. Esa decisión de formato
(PRF vs. setpoint, qué va en qué columna) debe resolverse en
`construir_fila` o una función igual de externa a la caja negra, para que
COES pueda ajustar el formato de salida sin tocar tu modelo aprobado.

**Atribución de errores**: `main.m` envuelve las llamadas a la caja negra
(`preparar_entradas`/`sim`/`evaluar_pr21`/`evaluar_escalon`) en su propio
`try/catch`. Si tu modelo lanza un error, no se tumba el resto del lote
— se reporta explícitamente como `"Error en el Modelo Propio (caja
negra) — responsabilidad del agente"`, se omite ese archivo, y queda
trazable en el reporte (columna `Filtro=6`, ver `fila_error_modelo`) en
vez de perderse en un stack trace de consola. Si la prueba de escalón
(no la de correlación) es la que falla, el archivo sí se reporta, solo
que sin `RPNS`/`INC` (mismo valor por defecto `RPNS=100`/`INC=1` que cuando
R² no supera el umbral — ver la tabla de Filtro arriba).

## Validaciones adicionales específicas de tu modelo

`validar_unidades` solo aplica los filtros/umbrales que COES define por
igual para **todas** las centrales (ver tabla arriba). No incluye — ni
puede incluir, porque depende de la topología de cada modelo — ninguna
validación adicional que tu central necesite antes de considerar un
periodo como evaluable.

**Caso real que motivó esta nota**: un modelo de 3 unidades evaluaba el
filtro de potencia estable (±5%) sobre la **suma** de las 3 unidades a
nivel central, en vez de por unidad. Eso dejó pasar un periodo en el que
una unidad individual estaba en plena rampa de carga/descarga (apagándose)
mientras las otras compensaban: a nivel central la potencia total se veía
estable, pero el periodo no era representativo para esa unidad en
particular — y ni la validación del modelo ni el validador de COES lo
detectaron, porque ambos evaluaban el agregado, no cada unidad.

Si tu modelo tiene una topología similar (varias unidades agregadas a una
sola central, grupos que pueden operar de forma independiente, etc.), es
tu responsabilidad agregar esa validación adicional — por ejemplo en tu
copia de `validar_unidades` o `preparar_entradas` (sección "Ejemplo" de
`utils.m`) — y **documentarla explícitamente en tu Informe de Sustento**.
COES no asume ningún control adicional que no esté declarado ahí; un
control de errores no declarado que termine excluyendo selectivamente
periodos "convenientes" para el modelo no va a pasar la revisión.

## Por qué `RA = 3.5` fijo

Al revisar modelos existentes de distintas centrales, `RA` variaba por
archivo (cada empresa lo tenía hardcodeado en un valor distinto). COES
fijó `RA = 3.5` como valor único para todas las centrales (igual al `RA`
de `config.py` y `validador/config_validador.py` del proyecto Python) —
por eso `config_modelo.m` lo trae fijo en `3.5`, no como parámetro por
central.

## Sobre generalizar esto a una API que corra `main` por central

La estructura (`main.m` + `config_modelo.m` + `utils.m`) sí se puede
estandarizar y automatizar igual para cualquier central que envíe su
modelo. Lo que **no** se puede generalizar automáticamente es el contenido
de `preparar_entradas` (qué variables exponer al workspace) y de
`evaluar_pr21`/`evaluar_escalon` (qué señales de salida leer), porque
dependen de decisiones internas del `.slx` de cada empresa — incluyendo
callbacks `InitFcn` ocultos como el que encontramos acá. En la práctica,
onboardear una central nueva a este esquema requiere un paso manual único:
abrir su `.slx`, revisar Model Properties → Callbacks e Inputs/Outputs, y
llenar esos dos archivos — después de eso, sí queda listo para que la API
solo dispare `matlab -batch "main"` en la carpeta de esa central sin
intervención humana en cada corrida.

## Relación con el validador Python

`validar_unidades` (dentro de `utils.m`) replica exactamente los mismos
umbrales que
[`validador/diagnostico_filtros.py`](../validador/diagnostico_filtros.py) (ventanas
301/241 muestras, umbrales 20%/20%/15%, `c5 < 2%`, potencia estable ±5%),
para que el chequeo previo a simular sea consistente entre ambos lados
(MATLAB y Python) del proceso de revisión de COES.

## Manual de uso

El manual (`Manual_Uso_Plantilla_PR21.docx`/`.pdf`) y el script que lo
genera (`generar_manual.js`) **no viven aquí** — están en
[`docs/manual_plantilla_pr21/`](../docs/manual_plantilla_pr21/), a
propósito: son uso interno de COES, no algo que se comparta con los
agentes junto con esta plantilla. El script lee `main.m`/
`config_modelo.m`/`utils.m` directo de esta carpeta, así que el anexo de
código del manual siempre queda sincronizado con la plantilla real sin
necesidad de copiar nada.
