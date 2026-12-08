#!/usr/bin/env python3
"""
analizar_tramos.py — Orquestador Python del ajuste del Modelo Estandar COES
(PR-21, Anexo 3, Fig. A3.2) por tramos de 5 minutos.

Reparto de trabajo:
  Python (este archivo)          MATLAB / Simulink (via MATLAB Engine)
  ---------------------          --------------------------------------
  lee los Libro_RPF_*.csv        puente_python.m -> utils.m/evaluar_unidad
  arma los tramos de 5 min         - simula modelos/Modelo_Estandar_COES.slx
  detecta URS/AGC por tramo        - estima BM, R, T, Pref, Cinicial (lsqnonlin)
  correlacion P-f (diagnostico)    - R2, escalon fn-dfmax, dP0, %RPNS, INC
  graficos, boxplots y CSV

  La normativa (BM, %RA, TAp, umbral R2, rangos de estimacion...) se toma de
  config_modelo.m, igual que main.m; aqui solo se puede sobrescribir.

Salidas (carpeta de salida):
  <archivo>.png          series medida/modelo + boxplot del error por unidad
  resumen_archivos.png   boxplots de R2, %E, T, BM por archivo
  tramos.csv             una fila por archivo x tramo x unidad

Requisitos: ver requirements.txt (MATLAB R2024a + Simulink + Optimization
Toolbox, Python 3.9-3.11, matlabengine, numpy, pandas, matplotlib).

Uso (con el venv activado):
  python analizar_tramos.py                                   # valores de CONFIG
  python analizar_tramos.py --datos D:/CentralY --salida D:/CentralY/res --pef 120 120 --pmt 40 40
  python analizar_tramos.py --archivos a.csv b.csv --largo 241
  python analizar_tramos.py --config central_y.json
  python analizar_tramos.py --sesion        # usa un MATLAB ya abierto (matlab.engine.shareEngine)
  python analizar_tramos.py --modelo carhuac --perfil andritz2018 --datos datos_curated/carhuac/g1 --pef 10 --pmt 1
  python analizar_tramos.py --help
"""

from __future__ import annotations

import argparse
import copy
import csv
import glob
import io
import json
import os
import sys
import time
from dataclasses import dataclass, field

import numpy as np
import pandas as pd

import matplotlib
matplotlib.use("Agg")                     # sin ventanas: solo exporta PNG
import matplotlib.pyplot as plt
from matplotlib.gridspec import GridSpec

RAIZ = os.path.dirname(os.path.abspath(__file__))

# =============================================================================
#  CONFIGURACION DEL ORQUESTADOR. Se puede sobrescribir con --config (JSON)
#  y con argumentos de linea de comandos.
# =============================================================================
CONFIG = {
    # Entradas / salidas
    "rutaDatos":  os.path.join(RAIZ, "datos_CentralX"),
    "rutaSalida": os.path.join(RAIZ, "resultados", "analisis_tramos_py"),
    "patron":     "Libro_RPF_*.csv",
    "rutaMatlab": RAIZ,               # carpeta con config_modelo.m, utils.m, puente_python.m

    # Datos por unidad, en el MISMO orden que los codigos del CSV.
    # None = usar los de config_modelo.m. Un solo valor = todas las unidades.
    "PEf": None,
    "PMT": None,

    # Tramos
    "largoTramo": 301,    # muestras (5 min a 1 muestra/s)
    "pasoTramo":  300,    # tramos consecutivos (comparten el segundo de borde)
    "maxDesfase": 60,     # [s] para la correlacion P-f

    # Sobrescrituras de config_modelo.m (vacio = usar el .m tal cual). Ej.:
    #   {"BM": 0.03, "TAp": 30, "estimacion": {"maxEvaluaciones": 200}}
    "modelo": {},

    "esURS": "auto",      # "auto" | true | false (deteccion de columnas Consigna/AGC)
}


# =============================================================================
#  1) LECTURA DEL LIBRO_RPF
# =============================================================================
@dataclass
class LibroRPF:
    archivo: str
    codigos: list
    tipoOriginal: list      # Filtro CDA por unidad (fila 2)
    P: np.ndarray           # nMuestras x nUnidades
    F: np.ndarray
    auxiliares: np.ndarray  # columnas extra (URS: [Consigna, AGC] por unidad)

    @property
    def nMuestras(self) -> int:
        return self.P.shape[0]


def _num(s: str) -> float:
    try:
        return float(s)
    except (TypeError, ValueError):
        return np.nan


def cargar_libro_rpf(ruta: str) -> LibroRPF:
    """Formato: fila1 Codigos,c1,c1,c2,c2,... | fila2 Filtro/Hora,tipo,seg,... |
    fila3 Consistencia | fila4+ idx,P1,F1,P2,F2,...,[auxiliares].
    Misma interpretacion que utils.m/cargar_libro_rpf."""
    with open(ruta, newline="", encoding="utf-8-sig") as fh:
        filas = list(csv.reader(fh))
    if len(filas) < 4:
        raise ValueError("archivo sin datos")

    cods = [_num(s) for s in filas[0][1:]]
    unicos = list(dict.fromkeys(int(round(c)) for c in cods if not np.isnan(c)))
    nEq = len(unicos)

    tipoHora = [_num(s) for s in filas[1][1:]]
    tipoHora += [np.nan] * (2 * nEq - len(tipoHora))

    datos = [[_num(s) for s in fila] for fila in filas[3:] if any(c.strip() for c in fila)]
    raw = np.full((len(datos), max(len(f) for f in datos)), np.nan)
    for k, f in enumerate(datos):
        raw[k, :len(f)] = f
    if raw.shape[1] < 1 + 2 * nEq:
        raise ValueError(f"se esperaban {2*nEq} columnas de P/F y hay {raw.shape[1]-1}")

    pf = raw[:, 1:1 + 2 * nEq]                        # col 0 = indice de segundo
    return LibroRPF(
        archivo=ruta, codigos=unicos,
        tipoOriginal=[int(x) if not np.isnan(x) else -1 for x in tipoHora[0:2 * nEq:2]],
        P=pf[:, 0::2], F=pf[:, 1::2], auxiliares=raw[:, 1 + 2 * nEq:])


def por_unidad(valor, n: int, nombre: str) -> np.ndarray:
    v = np.asarray(valor, dtype=float).ravel()       # matlab.double 1xN -> vector plano
    if v.size == 1:
        return np.repeat(v, n)
    if v.size != n:
        raise ValueError(f"el archivo trae {n} unidades pero hay {v.size} valores de {nombre}; "
                         "deben coincidir en cantidad y orden")
    return v


def info_urs(aux: np.ndarray, i: int, nEq: int, esURScfg) -> dict:
    """Datos de AGC de la unidad i (indice 0) en el tramo (= utils.m/info_urs)."""
    tieneCols = aux.shape[1] >= 2 * nEq
    esURS = tieneCols if isinstance(esURScfg, str) else bool(esURScfg)
    if esURS and not tieneCols:
        raise ValueError("esURS = true pero el archivo no trae columnas [Consigna, AGC]")
    urs = {"esURS": esURS, "regulando": False, "setPointProm": float("nan"), "condAGC": -1000.0}
    if esURS:
        consigna, agc = aux[:, 2 * i], aux[:, 2 * i + 1]
        urs["regulando"] = bool(np.all(agc == 1))
        urs["setPointProm"] = float(np.mean(consigna))
        urs["condAGC"] = float(urs["regulando"])
    return urs


def correlacion_desfasada(P, f, maxLag):
    """Mayor correlacion entre P(t) y -f(t-d), d = 0..maxLag (la RPF sube P si f baja)."""
    cmax, lag = 0.0, 0
    for d in range(0, min(maxLag, len(P) - 2) + 1):
        a, b = P[d:], -f[:len(f) - d]
        if np.std(a) == 0 or np.std(b) == 0:
            continue
        r = np.corrcoef(a, b)[0, 1]
        if r > cmax:
            cmax, lag = float(r), d
    return cmax, lag


# =============================================================================
#  2) PUENTE CON MATLAB / SIMULINK
# =============================================================================
class MotorSimulink:
    """Mantiene UNA sesion de MATLAB y el .slx abierto (Fast Restart) durante
    todo el lote. Usar con 'with': al salir cierra el modelo (y MATLAB, si
    lo inicio este script)."""

    def __init__(self, rutaMatlab: str, overrides: dict, usarSesion: bool = False):
        self.rutaMatlab, self.overrides, self.usarSesion = rutaMatlab, overrides, usarSesion
        self.eng = None
        self.propio = False
        self.cfg = {}

    def __enter__(self):
        import matlab.engine                         # import diferido: --help no necesita MATLAB
        self._matlab = matlab
        t0 = time.time()
        sesiones = matlab.engine.find_matlab() if self.usarSesion else ()
        if sesiones:
            print(f"Conectando a la sesion MATLAB compartida '{sesiones[0]}'...")
            self.eng = matlab.engine.connect_matlab(sesiones[0])
        else:
            if self.usarSesion:
                print("No hay sesion compartida (en MATLAB: matlab.engine.shareEngine). Se inicia una nueva.")
            print("Iniciando MATLAB (tarda unos segundos)...")
            self.eng = matlab.engine.start_matlab("-nodesktop")
            self.propio = True
        self.eng.addpath(self.rutaMatlab, nargout=0)
        self.cfg = self.eng.puente_python("abrir", self._a_matlab(self.overrides), nargout=1)
        print(f"MATLAB listo en {time.time()-t0:.0f} s | modelo {self.cfg['modelo']}.slx")
        return self

    def __exit__(self, *exc):
        if self.eng is not None:
            try:
                self.eng.puente_python("cerrar", nargout=0)
            finally:
                if self.propio:
                    self.eng.quit()
        return False

    def _a_matlab(self, v):
        """Convierte dict/list/numpy de Python a tipos que acepta el Engine."""
        if isinstance(v, dict):
            return {k: self._a_matlab(x) for k, x in v.items()}
        if isinstance(v, (list, tuple, np.ndarray)):
            return self._matlab.double(np.asarray(v, dtype=float).ravel().tolist())
        if isinstance(v, (bool, np.bool_)):
            return bool(v)
        if isinstance(v, (int, float, np.integer, np.floating)):
            return float(v)
        return v

    def evaluar(self, P, f, PEf, PMT, urs) -> dict:
        """Una unidad, un tramo -> dict con numpy arrays (Psim, tEsc, Pesc)."""
        salida = io.StringIO()
        r = self.eng.puente_python("evaluar", self._a_matlab(P), self._a_matlab(f),
                                   float(PEf), float(PMT), self._a_matlab(urs),
                                   nargout=1, stdout=salida, stderr=salida)
        res = {}
        for k, v in r.items():
            arr = np.asarray(v, dtype=float).ravel()
            res[k] = arr if arr.size > 1 or k in ("Psim", "tEsc", "Pesc") else float(arr[0])
        return res


# =============================================================================
#  3) ANALISIS POR TRAMOS
# =============================================================================
def es_carhuac(motor) -> bool:
    return str(motor.cfg.get("tipoModelo", "estandar")).lower() == "carhuac"


def nombre_modelo(motor) -> str:
    return f"carhuac_{motor.cfg['perfil']}" if es_carhuac(motor) else "estandar"


@dataclass
class Caso:
    nombre: str
    codigos: list
    tramos: list = field(default_factory=list)   # dicts: inicio, i, P, res, corrMax, desfase
    motivo: str = ""


def analizar_archivo(ruta: str, cfg: dict, motor: MotorSimulink, filas: list) -> Caso:
    nombre = os.path.splitext(os.path.basename(ruta))[0]
    d = cargar_libro_rpf(ruta)
    nEq = len(d.codigos)
    PEf = por_unidad(cfg["PEf"] if cfg["PEf"] is not None else motor.cfg["PEf"], nEq, "PEf")
    PMT = por_unidad(cfg["PMT"] if cfg["PMT"] is not None else motor.cfg["PMT"], nEq, "PMT")
    filtro = d.tipoOriginal[0]
    L, paso = int(cfg["largoTramo"]), int(cfg["pasoTramo"])
    print(f"\n== {nombre}  (Filtro CDA={filtro}, {d.nMuestras} muestras, unidades {d.codigos})")

    caso = Caso(nombre, d.codigos)
    if d.nMuestras < L:
        caso.motivo = f"Solo {d.nMuestras} muestras (< {L})"
    elif not np.any(np.nan_to_num(d.P) != 0):
        caso.motivo = f"Sin datos: P = 0 en todo el archivo (Filtro CDA = {filtro})"
    if caso.motivo:
        print("   " + caso.motivo)
        return caso

    omitidos = {"parada": 0, "incompleto": 0}
    for t0 in range(0, d.nMuestras - L + 1, paso):
        idx = slice(t0, t0 + L)
        for i, cod in enumerate(d.codigos):
            P, f = d.P[idx, i], d.F[idx, i]
            if np.all(np.nan_to_num(P) == 0):
                omitidos["parada"] += 1                # unidad parada en este tramo
                continue
            if np.isnan(P).any() or np.isnan(f).any():
                omitidos["incompleto"] += 1            # celdas vacias (arranque/parada, hueco)
                continue
            try:
                urs = info_urs(d.auxiliares[idx, :], i, nEq, cfg["esURS"])
                res = motor.evaluar(P, f, PEf[i], PMT[i], urs)
            except Exception as ex:                    # noqa: BLE001 — se informa y sigue
                msg = str(ex).strip().splitlines()[0] if str(ex).strip() else type(ex).__name__
                print(f"   tramo {t0:4d}-{t0+L-1:4d} s  [{cod}]  ERROR: {msg}")
                continue
            cmax, lag = correlacion_desfasada(P, f, int(cfg["maxDesfase"]))
            caso.tramos.append(dict(inicio=t0, i=i, P=P, res=res, corrMax=cmax, desfase=lag))
            prefFija = urs["esURS"] and urs["regulando"]
            origenPref = (f"fija AGC, SetPoint={urs['setPointProm']:.2f}" if prefFija
                          else f"inicial={np.mean(P):.2f}")
            if es_carhuac(motor):
                print(f"   tramo {t0:4d}-{t0+L-1:4d} s  [{cod}]  R2={res['R2']:.3f}  "
                      f"P0={res['Cinicial']:6.2f} MW  apertura0={res['g0']*100:5.1f} %  "
                      f"dP0={res['dP0modelo']:+.3f} MW  RA={res['RA']:.2f} MW ({origenPref})  "
                      f"RPNS={res['RPNS']:5.1f} %  INC={res['INC']:.3f}  "
                      f"| corr P-f max={cmax:.2f} (desfase {lag} s)")
            else:
                print(f"   tramo {t0:4d}-{t0+L-1:4d} s  [{cod}]  R2={res['R2']:.3f}  "
                      f"%E={res['pctE']:7.2f}  BM={res['BM']*1000:5.1f} mHz  T={res['T']:6.1f} s  "
                      f"Pref={res['Pref']:7.2f} MW ({origenPref})  RA={res['RA']:.2f} MW  "
                      f"| corr P-f max={cmax:.2f} (desfase {lag} s)")
            filas.append(dict(
                Modelo=nombre_modelo(motor), Archivo=nombre, FiltroCDA=filtro, Inicio_s=t0, Codigo=cod,
                R2=res["R2"], Estatismo_pct=res["pctE"], BM_mHz=res["BM"] * 1000, T_s=res["T"],
                Pref_MW=res["Pref"], Cinicial_MW=res["Cinicial"], DeltaP0_MW=res["dP0modelo"],
                RA_MW=res["RA"], RPNS_pct=res["RPNS"], INC=res["INC"],
                CorrPF_max=cmax, Desfase_s=lag,
                PrefFijoAGC=int(urs["esURS"] and urs["regulando"]),
                Apertura0_pct=res.get("g0", np.nan) * 100))
    if any(omitidos.values()):
        print(f"   tramos omitidos: {omitidos['parada']} con la unidad parada (P = 0), "
              f"{omitidos['incompleto']} con datos vacios (NaN)")
    if not caso.tramos and not caso.motivo:
        caso.motivo = "Ningun tramo completo con la unidad en operacion"
    return caso


# =============================================================================
#  4) GRAFICOS
# =============================================================================
def grafico_archivo(c: Caso, carpeta: str, carhuac: bool = False):
    nU = len(c.codigos)
    ncol = max(nU, 3)
    fig = plt.figure(figsize=(4.3 * ncol, 8.5), constrained_layout=True)
    fig.suptitle(c.nombre, fontweight="bold")

    if not c.tramos:
        ax = fig.add_subplot(111)
        ax.axis("off")
        ax.text(0.5, 0.5, c.motivo or "Sin resultados", ha="center", va="center", fontsize=14)
        fig.savefig(os.path.join(carpeta, c.nombre + ".png"), dpi=110)
        plt.close(fig)
        return

    gs = GridSpec(3, ncol, figure=fig)
    errores, etiquetas = [], []
    for i, cod in enumerate(c.codigos):
        ax = fig.add_subplot(gs[0:2, i])
        ax.grid(True, alpha=0.4)
        sel = [s for s in c.tramos if s["i"] == i]
        if not sel:
            ax.set_title(f"{cod}: no opero")
            continue
        for k, s in enumerate(sel):
            t = s["inicio"] + np.arange(s["P"].size)
            ax.plot(t, s["P"], color="0.65", lw=0.9, label="Medida" if k == 0 else None)
            ax.plot(t, s["res"]["Psim"], color="#d9541a", lw=1.5, label="Modelo (Simulink)" if k == 0 else None)
        R2s = [s["res"]["R2"] for s in sel]
        txt = f"{R2s[0]:.3f}" if len(R2s) == 1 else f"{np.median(R2s):.2f} (mediana de {len(R2s)})"
        ax.set_title(f"Unidad {cod}   R² = {txt}")
        ax.set_xlabel("t [s]")
        ax.set_ylabel("P [MW]")
        if i == 0:
            ax.legend(loc="best")
        errores.append(np.concatenate([s["P"] - s["res"]["Psim"] for s in sel]))
        etiquetas.append(str(cod))

    ax = fig.add_subplot(gs[2, 0:ncol - 1])
    ax.boxplot(errores, tick_labels=etiquetas, flierprops=dict(marker=".", markersize=3))
    ax.axhline(0, ls=":", color="k")
    ax.grid(True, alpha=0.4)
    ax.set_ylabel("P medida − P modelo [MW]")
    ax.set_xlabel("Unidad")
    ax.set_title("Error del ajuste por unidad (boxplot)")

    ax = fig.add_subplot(gs[2, ncol - 1])
    ax.axis("off")
    if carhuac:
        lineas = ["Unidad Inicio   R2    P0  g0%    dP0  RPNS"]
        for s in c.tramos:
            r = s["res"]
            lineas.append(f"{c.codigos[s['i']]:<6} {s['inicio']:5d} {r['R2']:5.2f} {r['Cinicial']:5.2f} "
                          f"{r['g0']*100:4.0f} {r['dP0modelo']:6.3f} {r['RPNS']:5.1f}")
        titulo = "Resultados (P0, dP0 en MW)"
    else:
        lineas = ["Unidad Inicio   R2     %E     BM     T  corrPF"]
        for s in c.tramos:
            r = s["res"]
            lineas.append(f"{c.codigos[s['i']]:<6} {s['inicio']:5d} {r['R2']:5.2f} {r['pctE']:6.1f} "
                          f"{r['BM']*1000:5.1f} {r['T']:5.1f}  {s['corrMax']:5.2f}")
        titulo = "Parametros estimados (BM mHz, T s)"
    ax.text(0, 1, "\n".join(lineas[:22]), va="top", family="monospace", fontsize=8)
    ax.set_title(titulo)

    fig.savefig(os.path.join(carpeta, c.nombre + ".png"), dpi=110)
    plt.close(fig)


def grafico_resumen(df: pd.DataFrame, umbralR2: float, carpeta: str, modelo: str = "estandar"):
    df = df.copy()
    df["Arch"] = df["Archivo"].str.replace("Libro_RPF_", "", regex=False)
    archivos = list(dict.fromkeys(df["Arch"]))
    carhuac = modelo.startswith("carhuac")
    if carhuac:
        metricas = [("R2", "R²"), ("DeltaP0_MW", "ΔP0 del modelo en TAp [MW]"),
                    ("RPNS_pct", "%RPNS [%]"), ("Apertura0_pct", "Apertura inicial [%]")]
        titulo = f"Modelo no lineal Carhuac ({modelo.split('_', 1)[1]}, parametros declarados)"
    else:
        metricas = [("R2", "R²"), ("Estatismo_pct", "%E [%]"), ("T_s", "T [s]"), ("BM_mHz", "BM [mHz]")]
        titulo = "Ajuste del Modelo Estandar COES (Simulink)"
    rng = np.random.default_rng(0)

    fig, axs = plt.subplots(2, 2, figsize=(14, 9), constrained_layout=True)
    fig.suptitle(f"{titulo} por tramos de 5 min "
                 f"({len(df)} tramos-unidad)", fontweight="bold")
    for ax, (col, etiqueta) in zip(axs.flat, metricas):
        datos = [df.loc[df["Arch"] == a, col].to_numpy() for a in archivos]
        ax.boxplot(datos, tick_labels=archivos, showfliers=False)
        for k, y in enumerate(datos, start=1):
            ax.scatter(k + rng.uniform(-0.15, 0.15, y.size), y, s=18, alpha=0.6)
        ax.set_title(etiqueta)
        ax.set_ylabel(etiqueta)
        ax.grid(True, alpha=0.4)
        ax.tick_params(axis="x", rotation=20)
        if col == "R2":
            ax.axhline(umbralR2, ls="--", color="r", label=f"umbral {umbralR2:.1f}")
            ax.set_ylim(0, 1)
            ax.legend(loc="upper right")
        if col == "Estatismo_pct" and not carhuac:
            ax.set_yscale("log")                 # %E va de 0.5 a 500
    fig.savefig(os.path.join(carpeta, "resumen_archivos.png"), dpi=110)
    plt.close(fig)


# =============================================================================
#  5) PROGRAMA PRINCIPAL
# =============================================================================
def _mezclar(base: dict, extra: dict) -> dict:
    for k, v in extra.items():
        if isinstance(v, dict) and isinstance(base.get(k), dict):
            _mezclar(base[k], v)
        else:
            base[k] = v
    return base


def leer_argumentos(argv=None) -> tuple[dict, argparse.Namespace]:
    ap = argparse.ArgumentParser(
        description="Evalua por tramos de 5 min el Modelo Estandar COES (ajuste de parametros) "
                    "o el modelo no lineal de Carhuac (parametros declarados, sin ajuste).")
    ap.add_argument("--modelo", choices=["estandar", "carhuac"],
                    help="modelo a evaluar (por defecto, cfg.tipoModelo de config_modelo.m)")
    ap.add_argument("--perfil", choices=["andritz2018", "pes"],
                    help="solo carhuac: HYGOV del correo Andritz o PI de potencia del PES")
    ap.add_argument("--unidad", type=int, choices=[1, 2], help="solo carhuac: 1 = G1, 2 = G2")
    ap.add_argument("--config", help="JSON con claves de CONFIG a sobrescribir")
    ap.add_argument("--datos", help="carpeta con los Libro_RPF_*.csv")
    ap.add_argument("--archivos", nargs="+", help="CSV puntuales (en vez de --datos/--patron)")
    ap.add_argument("--salida", help="carpeta de resultados")
    ap.add_argument("--patron", help="patron de archivos, p. ej. 'Libro_RPF_*.csv'")
    ap.add_argument("--pef", nargs="+", type=float, help="PEf por unidad [MW]")
    ap.add_argument("--pmt", nargs="+", type=float, help="PMT por unidad [MW]")
    ap.add_argument("--bm", type=float, help="banda muerta normativa [Hz] (sobrescribe config_modelo.m)")
    ap.add_argument("--largo", type=int, help="muestras por tramo (301 = 5 min)")
    ap.add_argument("--paso", type=int, help="avance entre tramos (300)")
    ap.add_argument("--sin-estimacion", action="store_true", help="simular solo con condiciones iniciales")
    ap.add_argument("--sesion", action="store_true", help="conectar a un MATLAB ya abierto y compartido")
    a = ap.parse_args(argv)

    cfg = copy.deepcopy(CONFIG)
    if a.config:
        with open(a.config, encoding="utf-8") as fh:
            _mezclar(cfg, json.load(fh))
    for clave, valor in [("rutaDatos", a.datos), ("rutaSalida", a.salida), ("patron", a.patron),
                         ("PEf", a.pef), ("PMT", a.pmt), ("largoTramo", a.largo), ("pasoTramo", a.paso)]:
        if valor is not None:
            cfg[clave] = valor
    if a.bm is not None:
        cfg["modelo"]["BM"] = a.bm
    if a.sin_estimacion:
        cfg["modelo"].setdefault("estimacion", {})["activar"] = False
    if a.modelo:
        cfg["modelo"]["tipoModelo"] = a.modelo
    if a.perfil or a.unidad:
        car = cfg["modelo"].setdefault("carhuac", {})
        if a.perfil:
            car["perfil"] = a.perfil
        if a.unidad:
            car["unidad"] = a.unidad
    if a.salida is None and cfg["modelo"].get("tipoModelo") == "carhuac":
        perfil = cfg["modelo"].get("carhuac", {}).get("perfil", "andritz2018")
        cfg["rutaSalida"] = cfg["rutaSalida"] + f"_carhuac_{perfil}"
    return cfg, a


def main(argv=None) -> int:
    cfg, a = leer_argumentos(argv)
    archivos = a.archivos or sorted(glob.glob(os.path.join(cfg["rutaDatos"], cfg["patron"])))
    if not archivos:
        print(f"No hay archivos '{cfg['patron']}' en {cfg['rutaDatos']}", file=sys.stderr)
        return 1
    os.makedirs(cfg["rutaSalida"], exist_ok=True)
    print(f"{len(archivos)} archivo(s) | tramo {cfg['largoTramo']} muestras, paso {cfg['pasoTramo']}")

    filas, casos = [], []
    t0 = time.time()
    with MotorSimulink(cfg["rutaMatlab"], cfg["modelo"], a.sesion) as motor:
        m = motor.cfg
        print(f"Normativa (config_modelo.m): %RA={m['RA']}  BM={m['BM']} Hz  TAp={m['TAp']} s  "
              f"umbral R2={m['umbralR2']}"
              + ("" if es_carhuac(motor) else f"  estimacion={'si' if m['estimacionActiva'] else 'no'}"))
        if es_carhuac(motor):
            print(f"Modelo no lineal Carhuac, perfil '{m['perfil']}': parametros DECLARADOS, sin ajuste "
                  "(la estimacion no aplica). Pref = P0 = promedio de los 5 primeros s del tramo; "
                  "apertura inicial g0 en regimen permanente")
        else:
            print("Pref: se calcula por tramo y unidad -> inicial = promedio de P del tramo, luego "
                  + ("estimada por lsqnonlin" if m['estimacionActiva'] else "sin estimar")
                  + "; URS con AGC=1 todo el tramo -> fija en el SetPoint promedio")
        for ruta in archivos:
            try:
                casos.append(analizar_archivo(ruta, cfg, motor, filas))
            except Exception as ex:                    # noqa: BLE001
                nombre = os.path.splitext(os.path.basename(ruta))[0]
                print(f"\n== {nombre}: se omite ({ex})")
                casos.append(Caso(nombre, [], motivo=f"Error: {ex}"))
        umbralR2 = float(m["umbralR2"])
        modelo = nombre_modelo(motor)

    for c in casos:
        grafico_archivo(c, cfg["rutaSalida"], modelo.startswith("carhuac"))
    if filas:
        df = pd.DataFrame(filas)
        df.to_csv(os.path.join(cfg["rutaSalida"], "tramos.csv"), index=False)
        grafico_resumen(df, umbralR2, cfg["rutaSalida"], modelo)
    else:
        print("\nNingun tramo evaluado: no se genera tramos.csv ni el resumen.")

    print(f"\nListo en {time.time()-t0:.0f} s. Graficos y tabla en {cfg['rutaSalida']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
