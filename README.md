# Evaluación RPF PR-21 — Modelo Estándar del COES

Evalúa la Regulación Primaria de Frecuencia (RPF) en estado normal según el
**Procedimiento Técnico COES N°21, Anexo 3**, usando el **Modelo Estándar**
del COES (numeral 2.2, Figura A3.2) implementado en Simulink. Hay un único
punto de entrada (`main.m`).

Documentos de referencia (en `info/`):
- `21 Reserva Rotante para Regulación Primaria de Frecuencia.pdf` — PR-21 vigente
- `Metodología de Evaluación en Estado Normal - PR N°21-COES.pdf` — Metodología (2017)

## Uso rápido

```matlab
>> main                                   % evalúa todos los Libro_RPF_*.csv
>> cd modelos; probar_modelo_estandar      % un caso, con gráficos (para aprender)
```

Requiere MATLAB con **Simulink** y **Optimization Toolbox** (`lsqnonlin`).
Probado en MATLAB R2024a.

## Estructura

```
main.m                  ← punto de entrada: recorre archivos y unidades
config_modelo.m          ← ÚNICO archivo a editar (rutas, PEf/PMT, normativa)
utils.m                   ← toda la lógica (generales + modelo estándar)
analizar_tramos.m         ← ajuste por tramos de 5 min (MATLAB)
analizar_tramos.py        ← lo mismo, orquestado desde Python (simula en Simulink)
puente_python.m           ← interfaz Python ↔ utils.m/.slx (MATLAB Engine)
requirements.txt          ← librerías Python y software requerido
.venv/                    ← entorno virtual Python 3.11 (local, no se distribuye)
modelos/
  Modelo_Estandar_COES.slx        ← modelo de la Fig. A3.2 (generado por script)
  crear_modelo_estandar_coes.m    ← reconstruye el .slx bloque por bloque
  parametros_estandar_coes.m      ← condiciones iniciales (Metodología, lámina 17)
  probar_modelo_estandar.m        ← evalúa 1 unidad y grafica cada paso
  generar_datos_prueba.m          ← crea un Libro_RPF sintético con respuesta conocida
datos_CentralX/           ← Libro_RPF_*.csv a evaluar
resultados/               ← <archivo>_<codigo>.mat (oficial), resumen CSV y log
info/                     ← PR-21 y Metodología (PDF)
_historial/               ← versiones anteriores, solo referencia
```

## El modelo (Figura A3.2)

```
fn ─(+)─Δf─[Banda muerta ±BM]─[1/R]─ΔP─(+)─[1/(1+sT), P(0)=Cinicial]─[Saturación]─► P'
f  ─(−)┘                          Pref ─┘
```

Ecuación: **T·dP/dt + P = Pref + DeadZone(fn − f, BM) / R**. Si la frecuencia
cae, Δf > 0 y la unidad sube potencia. Saturación en
`[Min(PMT, Pmin), Max(PEf, Pmax)]`. Estatismo: `%E = PEf·R·100 / fn` (fórmula 3).

El `.slx` **no guarda valores propios**: lee `f_in, fn, BM, R, Pref, T,
Cinicial, Pmax_lim, Pmin_lim, Tfin` y devuelve `P_sim` (1 muestra/s). Las
variables se pasan con `Simulink.SimulationInput` (sin `assignin`), y el lote
corre con *Fast Restart* para que la estimación no recompile el modelo en cada
simulación.

## Qué hace `main.m` por cada unidad

| Paso | Qué | Norma |
|---|---|---|
| 1 | Condiciones iniciales: BM=0.05, %E=5, T=10, Pref=promedio(P), Cinicial=Pref | Metodología, lámina 17 |
| 2 | Estima BM, R, T, Pref, Cinicial con `lsqnonlin` sobre el `.slx` (equivale a Simulink Design Optimization) | Anexo 3, 2.2 |
| 3 | R² entre P medida y P del modelo; si **R² < 0.7 → ΔP = 0** | Anexo 3, 4.a |
| 4 | Escalón `fn − Δfmax`, con `Δfmax = %En·%RA·60/10000 + BM` | Anexo 3, 1.1 y fórmula 4 |
| 5 | Aporte `ΔP0 = P(TAp) − Pref` | Anexo 3, 3 |
| 6 | `RA = %RA·Pref`; `%RPNS = max(1 − ΔP0/RA, 0)·100`; `INC = max(0.434·ln(%RPNS/100) + 1, 0)` | Anexo 3, 4.b, 4.d, 4.e |

La ventana es de 301 s (Filtro 1, 5 min) o 241 s (Filtros 2 y 3, 4 min).

## Filtro del CDA (celda B2) y qué se reporta

| Filtro | Significado | Se simula | Estado / RPNS / INC |
|---|---|---|---|
| 1, 2, 3 | Periodo evaluable y R² ≥ 0.7 | Sí | `EVALUADO`, valores calculados |
| 1, 2, 3 | Periodo evaluable pero R² < 0.7 | Sí | `R2_BAJO`, RPNS=100, INC=1 (ΔP=0 por norma) |
| 4 | El CDA no encontró periodo evaluable (datos en 0) | No | `NO_EVALUABLE`, RPNS=0, INC=0 (Anexo 3, 4.f) |
| 5 | Periodo evaluable, pero la central no operó | No | `NO_OPERATIVO`, −1000 |
| 6 *(interno)* | El modelo lanzó un error | Se intentó | `ERROR_MODELO`, −1000; el mensaje queda en el log |

Los Filtros 4 y 5 traen los mismos datos (todo en 0); solo se distinguen por B2.
Si una unidad no operó dentro de un archivo con Filtro 1/2/3, se reporta como
`NO_OPERATIVO` y las demás se evalúan normalmente.

## Centrales URS (AGC)

Con `cfg.esURS = 'auto'` (por defecto) se detecta por archivo: es URS si el
Libro_RPF trae, después de P/F, un par `[Consigna_MW, StatusAGC]` por unidad.

- Si la unidad tuvo **AGC = 1 durante toda la ventana**, `Pref` **no se estima**:
  se fija en el SetPoint promedio y `RA = %RA·SetPointprom` (Anexo 3, 2.2 y 4.b.ii).
- En el reporte, el valor de referencia va en `BasePoint` (y `Pref = −1000`);
  `Cond_AGC` = 1/0.

## Salidas

- **`resultados/<Libro_RPF>_<codigo>.mat`** — formato oficial: variable `salida`
  = `[tiempo(s), potencia del modelo(MW)]`, una por unidad evaluada.
- **`resultados/Resultados_Evaluacion_PR21.csv`** — resumen interno, una fila por
  unidad. Las 17 primeras columnas mantienen el esquema anterior (con `BM_mHz` y
  `P_TAp` renombradas para que el nombre diga lo que contienen). Se agregan
  `Estado, R_HzMW, Cinicial, DeltaP0_MW, RA_MW, dfmax_Hz, Ventana_s`.
  −1000 significa "no aplica".
- **`resultados/log_*.txt`** — todo lo impreso en consola.

## Datos de ejemplo

Los `Libro_RPF_0101_*.csv` son sintéticos: su potencia es **ruido sin relación
con la frecuencia**, así que todas las unidades dan `R2_BAJO`. Sirven para probar
los casos de Filtro 1–5 y URS.

`Libro_RPF_0201_1_sintetico.csv` (lo crea `generar_datos_prueba.m`) se generó
con el propio modelo, a partir de parámetros conocidos más ruido, para verificar
la estimación de punta a punta:

| Unidad | Real (%E / BM / T) | Estimado por `main` | Resultado |
|---|---|---|---|
| 701 | 4.0 / 33 mHz / 25 s | 4.14 / 31.5 mHz / 25.8 s | R²=0.99, RPNS=0 %, INC=0 |
| 702 | 8.0 / 20 mHz / 60 s | 7.80 / 19.5 mHz / 63.0 s | R²=0.92, RPNS=55 %, INC=0.74 |
| 703 | 60 / 45 mHz / 40 s | casi no regula | R²=0.08 → R2_BAJO, INC=1 |

## Orquestación desde Python (análisis por tramos de 5 min)

`analizar_tramos.py` hace el mismo proceso que `analizar_tramos.m`. Python
solo **orquesta**. La simulación y la estimación siguen en **Simulink**, con
el mismo `.slx` y el mismo `utils.m` que usa `main.m`:

```
analizar_tramos.py ──MATLAB Engine──► puente_python.m ──► utils.m/evaluar_unidad ──► Modelo_Estandar_COES.slx
 (lee CSV, tramos, URS,               (abrir / evaluar /     (lsqnonlin, R², escalón,
  correlación P-f, gráficos, CSV)      cerrar)                ΔP0, %RPNS, INC)
```

La normativa (BM, %RA, TAp, umbral R², rangos de estimación) se toma de
`config_modelo.m`. Desde Python solo se puede sobrescribir, con `--bm` o con la
clave `"modelo"` del JSON. Verificado: `tramos.csv` sale idéntico al de MATLAB,
con diferencias de ~1e-13.

**Requisitos:** ver `requirements.txt`. Hace falta MATLAB R2024a con Simulink y
Optimization Toolbox, y Python **3.9, 3.10 u 3.11**: el Engine de R2024a no
soporta 3.12+.

```bash
py -3.11 -m venv .venv
.venv\Scriptsctivate
python -m pip install -r requirements.txt

python analizar_tramos.py                                   # datos_CentralX, PEf/PMT de config_modelo.m
python analizar_tramos.py --datos D:/CentralY --salida D:/CentralY/res --pef 120 120 --pmt 40 40
python analizar_tramos.py --archivos a.csv b.csv --largo 241   # archivos puntuales, tramos de 4 min
python analizar_tramos.py --config central_y.json             # cualquier clave de CONFIG en JSON
python analizar_tramos.py --sesion   # reutiliza un MATLAB abierto (ahí: matlab.engine.shareEngine)
```

La salida por defecto es `resultados/analisis_tramos_py/`, con `<archivo>.png`,
`resumen_archivos.png` y `tramos.csv`. Un solo valor en `--pef` o `--pmt` se
aplica a todas las unidades. Arrancar MATLAB toma ~30-40 s. Con `--sesion` y un
MATLAB ya abierto, ese tiempo no se paga en cada corrida.

## Modelo no lineal de C.H. Carhuac (tubería no elástica)

`modelos/Modelo_Carhuac_NoLineal.slx` (se genera con `crear_modelo_carhuac.m`).
Tiene la misma interfaz que el modelo estándar: lee `f_in` y `Tfin`, y entrega
`P_sim` en MW. Los parámetros se pasan en el struct `pc` que arma
`parametros_modelo_carhuac.m`, con la fuente de cada valor anotada. Hay dos
perfiles:

| Perfil | Regulador | Parámetros |
|---|---|---|
| `'andritz2018'` (por defecto) | IEEE HYGOV | Correo de Andritz del 31/10/2018 (`info/Parametros Regulador G1.pdf`): R = 0.04, r = 0.27, Tr = 0.5 s, Tg = 8 s, Tw = 2.69 s, At = 1.5, Dturb = 0.3, qNL = 0.37, apertura 0–1.05, velocidad 60 s |
| `'pes'` | PI de potencia (DCO Fig. 4) | Ajustes de la puesta en servicio: Kp = 0.15, Ti = 9 s, estatismo 5 %, turbina ajustada a la tabla apertura-potencia-caudal |

La turbina y la tubería son las de la Fig. 1 del DCO, que es el HYGOV y
coincide con el libro, cap. 4, Fig. 4.9: `q = G√h`,
`Tw·dq/dt = 1 − h − fp·q²` y `Pm = At·h·(q − qNL) − Dt·G·Δω`.

### Evaluar el modelo Carhuac con el flujo PR-21 (sin ajuste)

`cfg.tipoModelo = 'carhuac'` (o `--modelo carhuac` en Python) cambia
`utils.m/evaluar_unidad` a `evaluar_unidad_carhuac`: se simula con los
parámetros **declarados** y no se estima nada. En cada tramo:
Pref = P0 = promedio de los 5 primeros segundos; la apertura inicial g0 se
calcula en régimen permanente; luego se aplican R², escalón fn − Δfmax, ΔP0 en
TAp, %RPNS e INC, igual que con el modelo estándar. BM y %E del CSV son los
equivalentes del modelo (T = NaN).

| Caso | MATLAB | Python |
|---|---|---|
| Modelo estándar COES | `config_modelo.m`: `cfg.tipoModelo = 'estandar'` → `>> main` o `>> analizar_tramos` | `python analizar_tramos.py` |
| Carhuac G1, perfil Andritz | `cfg.tipoModelo = 'carhuac'`, `cfg.carhuac.perfil = 'andritz2018'`, `cfg.rutaDatos = …/datos_curated/carhuac/g1`, `cfg.PEf = 10`, `cfg.PMT = 1` → `>> analizar_tramos` | `python analizar_tramos.py --modelo carhuac --datos datos_curated/carhuac/g1 --pef 10 --pmt 1` |
| Carhuac, perfil PES | `cfg.carhuac.perfil = 'pes'` | agregar `--perfil pes` |
| Carhuac G2 | `cfg.carhuac.unidad = 2` y datos de g2 | `--unidad 2 --datos datos_curated/carhuac/g2` |

Python guarda en `resultados/analisis_tramos_py_carhuac_<perfil>`; MATLAB en
`resultados/analisis_tramos_carhuac_<perfil>`. Así no se mezclan con los del
modelo estándar.

`modelos/probar_modelo_carhuac.m` compara los dos perfiles en tres pruebas:
régimen permanente, escalones de 10 min y ventanas reales de G1.

- **Régimen permanente:** el HYGOV del correo tiene un estatismo equivalente en
  potencia de R/At = 2.67 %. Ante 0.2 Hz entrega 1.26 MW, cuando el PES midió
  0.68 MW (5 %). El perfil `'pes'` sí reproduce el 5 %.
- **Dinámica:** el HYGOV no tiene sobrepaso y se asienta en ~28 s. El PI se
  pasa ~30 % y se asienta en 65–90 s.
- **Ventanas reales:** con P ≈ 5–6 MW, R² = 0.6–0.9 sin ajustar parámetros.
  Cerca de plena carga (≈ 10 MW), la potencia vuelve a su valor aunque la
  frecuencia siga desviada. Eso es compatible con el control de nivel
  (PES 7.11), no con el control de potencia.

## Curado de registros de la central (`curated.py`)

Convierte los registros SCADA al segundo (`Date/Time;kW tot;Freq`) de
`datos_carhuac/Registro Historico/G1 - G2/<G1|G2>/` al formato Libro_RPF.
Genera un archivo por unidad y día en `datos_curated/carhuac/<g1|g2>/Libro_RPF_<AAAAMMDD>_<G1|G2>.csv`.
También deja `reporte_dias.csv` (cobertura, segundos válidos, paradas) y
`reporte_archivos.csv`.

- Junta todos los archivos de cada unidad y separa por día **según la marca de
  tiempo real**. Hay archivos que abarcan 2 o 3 días, nombres que no coinciden
  con el contenido, bloques duplicados y archivos truncados a 4 MiB.
- Acepta `;` o `,` como separador, y horas `HH:MM`, `HH:MM:SS` o `HH:MM:SS.fff`.
  Con `HH:MM`, reconstruye el segundo según la posición dentro del minuto.
- Convierte kW a MW. Si la frecuencia viene vacía o fuera de [55, 65] Hz, deja
  la celda vacía (NaN). Los segundos sin registro quedan con las dos celdas vacías.
- `analizar_tramos.py` salta los tramos con la unidad parada o con celdas vacías.

```bash
python curated.py
python curated.py --codigos G1=<codigo COES> G2=<codigo COES>
python analizar_tramos.py --datos datos_curated/carhuac/g1 --pef <PEf G1> --pmt <PMT G1>
```

## Pendientes de confirmar con el COES

| Parámetro | Metodología 2017 | PR-21 vigente | En `config_modelo.m` |
|---|---|---|---|
| Banda muerta normativa `BM` | 0.05 Hz | ±0.030 Hz (8.1.c) | **0.05** — revisar |
| Umbral R² | 0.6 | 0.7 (4.a) | 0.7 |
| `m` del INC | por etapas | 0.434 (4.e) | 0.434 |
| `TAp` | 30 s | lo fija el COES por estudio | 30 |

No están implementadas: la delegación entre Encargadas/Delegantes (ΔPt con RE),
los Equipos RegFrec (Anexo 5), ni la regla de 22 días inconsistentes (4.g).
Hoy `ΔPt = ΔP0`.

## Para pasar luego a un Modelo Propio

La sección 2 de `utils.m` (`abrir_modelo`, `evaluar_unidad` y sus auxiliares) es
la "caja negra". Para evaluar el Modelo Propio de una central se reemplaza solo
esa sección y `cfg.modeloSimulink`, manteniendo lo que `evaluar_unidad` devuelve
(`par, pctE, P, Psim, tiempo, R2, dfmax, dP0, RA, RPNS, INC`). Así `main.m` y el
formato del reporte no cambian. Las decisiones de formato (qué va en `Pref`
o en `BasePoint`) se resuelven en `fila_resultado`, **fuera** de la caja negra, para
que el COES pueda ajustarlas sin tocar el modelo de la central.

La versión anterior de la plantilla (orientada a Modelo Propio con un `.slx`
de ejemplo) quedó en `_historial/v3_antes_modelo_estandar_coes/`.

## Por qué un `utils.m` con struct de function handles

MATLAB solo permite una función pública por archivo `.m`; las demás quedan
locales. `utils()` devuelve un struct con un handle (`@`) a cada función
local, y así `main.m` puede llamar `u.cargar_libro_rpf(...)`,
`u.evaluar_unidad(...)`, etc., con toda la lógica en un solo archivo.
