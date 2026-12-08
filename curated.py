#!/usr/bin/env python3
"""
curated.py — Convierte los registros al segundo de la central (formato SCADA
"Date/Time;kW tot;Freq") al formato Libro_RPF que usan main.m y
analizar_tramos.py (ver datos_CentralX/Libro_RPF_0201_1_sintetico.csv).

Entrada (por defecto):  datos_carhuac/Registro Historico/G1 - G2/<G1|G2>/RPF G* DDMMYYYY.csv
Salida  (por defecto):  datos_curated/carhuac/<g1|g2>/Libro_RPF_<AAAAMMDD>_<G1|G2>.csv
                        datos_curated/carhuac/reporte_dias.csv      (calidad por unidad y dia)
                        datos_curated/carhuac/reporte_archivos.csv  (que se leyo de cada archivo)

Formato de salida (1 fila = 1 segundo, dia completo 00:00:00 - 23:59:59):
    Codigos,<cod>,<cod>
    Filtro/Hora,<filtro>,<segundo de inicio>
    Consistencia
    0,<P MW>,<f Hz>
    1,<P MW>,<f Hz>
    ...

Por que se une TODO antes de separar por dia (y no archivo por archivo):
los registros originales no son homogeneos, y esto se encontro en ellos:
  - separador ';' o ','; hora 'HH:MM', 'HH:MM:SS' o 'HH:MM:SS.fff';
    dia con o sin cero ('5/11/2026')
  - archivos que abarcan 2-3 dias (p. ej. 'RPF G1 21112026' va del 20/11
    22:24 al 22/11 03:24) o cuyo nombre no coincide con su contenido
    ('RPF G1 26112026' trae el 24 y 25/11)
  - bloques exportados dos veces (marcas de tiempo duplicadas)
  - archivos truncados a 4 MiB (ultima linea cortada)
  - con la unidad parada: P = 0 y frecuencia vacia o sin sentido (21, 44 Hz)
Por eso se leen todos los archivos de la unidad, se reconstruye la marca de
tiempo de cada fila, se quitan los duplicados y se separa por dia calendario
segun la marca de tiempo REAL, no segun el nombre del archivo.

Celdas vacias en la salida:
  - segundo sin registro en ningun archivo     -> P y f vacios
  - frecuencia vacia o fuera de [fmin, fmax]    -> f vacia (P se conserva)
  main.m / analizar_tramos leen las celdas vacias como NaN; los tramos con
  NaN no se evaluan.

Uso:
  python curated.py
  python curated.py --origen "D:/otra/G1 - G2" --destino datos_curated/otra --unidades G1 G2
  python curated.py --codigos G1=45472 G2=45473 --filtro 1
  python curated.py --help
"""

from __future__ import annotations

import argparse
import glob
import os
import re
import sys

import numpy as np
import pandas as pd

RAIZ = os.path.dirname(os.path.abspath(__file__))

# =============================================================================
#  CONFIGURACION
# =============================================================================
CONFIG = {
    "origen":   os.path.join(RAIZ, "datos_carhuac", "Registro Historico", "G1 - G2"),
    "destino":  os.path.join(RAIZ, "datos_curated", "carhuac"),
    "patron":   "RPF {unidad} *.csv",     # dentro de <origen>/<unidad>/
    "unidades": ["G1", "G2"],

    # Codigo de cada unidad en la fila "Codigos" del Libro_RPF.
    # TODO: reemplazar por el codigo COES real de cada unidad.
    "codigos":  {"G1": 1, "G2": 2},

    "filtro":   1,          # valor de B2 (Filtro CDA); el CDA lo asigna en la practica
    "factorP":  0.001,      # kW -> MW
    "fmin":     55.0,       # [Hz] frecuencia fuera de rango -> se descarta (celda vacia)
    "fmax":     65.0,
    "minCobertura": 0.0,    # [%] no escribe dias con menos cobertura (0 = todos con algun dato)
}


# =============================================================================
#  1) LECTURA DE UN ARCHIVO SCADA
# =============================================================================
def leer_archivo(ruta: str) -> tuple[pd.DataFrame, dict]:
    """Devuelve DataFrame (t, P_kW, F) con la marca de tiempo reconstruida,
    y un dict con lo que se encontro en el archivo."""
    with open(ruta, encoding="latin-1", newline="") as fh:
        cabecera = fh.readline()
    sep = ";" if cabecera.count(";") >= cabecera.count(",") else ","

    df = pd.read_csv(ruta, sep=sep, header=None, skiprows=1, names=["ts", "P", "F"],
                     usecols=[0, 1, 2], dtype=str, encoding="latin-1",
                     on_bad_lines="skip", engine="python")
    filasLeidas = len(df)
    ts = df["ts"].fillna("").str.strip()

    # Resolucion de la marca de tiempo: con segundos o solo minutos
    conSeg = ts.str.fullmatch(r"\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}:\d{2}(\.\d+)?")
    soloMin = ts.str.fullmatch(r"\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}")
    validas = conSeg | soloMin
    if conSeg.sum() >= soloMin.sum():
        modo = "segundos"
        ok = conSeg
        t = pd.to_datetime(ts[ok].str.replace(r"\.\d+$", "", regex=True),
                           format="%d/%m/%Y %H:%M:%S", errors="coerce")
    else:
        modo = "minutos"
        ok = soloMin
        t = reconstruir_segundos(pd.to_datetime(ts[ok], format="%d/%m/%Y %H:%M", errors="coerce"))

    out = pd.DataFrame({
        "t": t,
        "P": pd.to_numeric(df.loc[ok, "P"].str.strip(), errors="coerce"),
        "F": pd.to_numeric(df.loc[ok, "F"].str.strip(), errors="coerce"),
    }).dropna(subset=["t"])

    info = {
        "archivo": os.path.basename(ruta),
        "separador": sep,
        "marca_tiempo": modo,
        "filas": filasLeidas,
        "filas_descartadas": int(filasLeidas - len(out)),   # lineas cortadas / formato raro
        "otra_resolucion": int((validas & ~ok).sum()),
        "desde": out["t"].min(),
        "hasta": out["t"].max(),
    }
    return out, info


def reconstruir_segundos(minuto: pd.Series) -> pd.Series:
    """Archivos con marca 'HH:MM' (60 filas por minuto, 1 fila/s): asigna el
    segundo por la posicion dentro del minuto. Si el PRIMER minuto esta
    incompleto (el archivo empieza en hh:mm:01, p. ej.), sus filas son los
    ULTIMOS segundos de ese minuto; en los demas, los primeros."""
    grupo = (minuto != minuto.shift()).cumsum()
    n = minuto.groupby(grupo).transform("size")
    pos = minuto.groupby(grupo).cumcount()
    seg = pos.copy()
    primero = grupo == grupo.iloc[0]
    seg[primero] = (60 - n[primero]) + pos[primero]
    return minuto + pd.to_timedelta(seg.clip(upper=59), unit="s")


# =============================================================================
#  2) UNIR ARCHIVOS DE UNA UNIDAD Y SEPARAR POR DIA
# =============================================================================
def serie_unidad(archivos: list[str]) -> tuple[pd.DataFrame, list[dict], dict]:
    partes, infos = [], []
    for ruta in archivos:
        df, info = leer_archivo(ruta)
        df["origen"] = info["archivo"]
        partes.append(df)
        infos.append(info)
        print(f"   {info['archivo']:26s} sep='{info['separador']}' marca={info['marca_tiempo']:8s} "
              f"filas={info['filas']:6d}  {info['desde']} -> {info['hasta']}"
              + (f"  [{info['filas_descartadas']} fila(s) descartada(s)]" if info["filas_descartadas"] else ""))

    todo = pd.concat(partes, ignore_index=True)
    dup = todo.duplicated("t", keep=False)
    conflictos = int(todo[dup].groupby("t")[["P", "F"]].nunique(dropna=False).gt(1).any(axis=1).sum())
    nDup = int(todo.duplicated("t").sum())
    serie = todo.drop_duplicates("t", keep="first").sort_values("t").set_index("t")
    return serie, infos, {"duplicados": nDup, "conflictos": conflictos}


def libro_dia(serie: pd.DataFrame, dia: pd.Timestamp, cfg: dict) -> tuple[pd.DataFrame, dict]:
    """Rejilla de 86400 s del dia; P en MW; f fuera de rango -> NaN."""
    rejilla = pd.date_range(dia, periods=86400, freq="s")
    d = serie.reindex(rejilla)
    P = d["P"] * cfg["factorP"]
    F = d["F"].where((d["F"] >= cfg["fmin"]) & (d["F"] <= cfg["fmax"]))
    hayFila = d["P"].notna() | d["F"].notna()

    calidad = {
        "segundos_con_registro": int(hayFila.sum()),
        "cobertura_pct": round(100 * hayFila.mean(), 2),
        "segundos_P_y_f_validos": int((P.notna() & F.notna()).sum()),
        "segundos_parada_P0": int((P.abs() < 1e-6).sum()),
        "f_vacia_o_fuera_de_rango": int((hayFila & F.isna()).sum()),
        "P_max_MW": round(float(P.max()), 3) if P.notna().any() else np.nan,
        "archivos_origen": " | ".join(sorted(d["origen"].dropna().unique())),
    }
    return pd.DataFrame({"P": P.to_numpy(), "F": F.to_numpy()}), calidad


def escribir_libro(ruta: str, codigo: int, filtro: int, datos: pd.DataFrame):
    """Mismo formato que datos_CentralX/Libro_RPF_*.csv."""
    P = np.where(np.isnan(datos["P"]), "", np.char.mod("%.4f", np.nan_to_num(datos["P"])))
    F = np.where(np.isnan(datos["F"]), "", np.char.mod("%.6f", np.nan_to_num(datos["F"])))
    idx = np.arange(len(datos)).astype(str)
    cuerpo = np.char.add(np.char.add(np.char.add(np.char.add(idx, ","), P), ","), F)
    with open(ruta, "w", newline="\n", encoding="utf-8") as fh:
        fh.write(f"Codigos,{codigo},{codigo}\n")
        fh.write(f"Filtro/Hora,{filtro},0\n")
        fh.write("Consistencia\n")
        fh.write("\n".join(cuerpo))
        fh.write("\n")


# =============================================================================
#  3) PROGRAMA PRINCIPAL
# =============================================================================
def leer_argumentos(argv=None) -> dict:
    ap = argparse.ArgumentParser(description="Convierte registros SCADA al segundo al formato Libro_RPF.")
    ap.add_argument("--origen", help="carpeta con una subcarpeta por unidad (G1, G2, ...)")
    ap.add_argument("--destino", help="carpeta de salida (se crea una subcarpeta por unidad)")
    ap.add_argument("--unidades", nargs="+", help="subcarpetas/unidades a procesar, p. ej. G1 G2")
    ap.add_argument("--patron", help="patron de archivo; {unidad} se reemplaza (def. 'RPF {unidad} *.csv')")
    ap.add_argument("--codigos", nargs="+", metavar="UNIDAD=COD", help="codigo por unidad, p. ej. G1=45472")
    ap.add_argument("--filtro", type=int, help="valor de Filtro (B2) a escribir")
    ap.add_argument("--min-cobertura", type=float, help="cobertura minima del dia [%%] para escribirlo")
    a = ap.parse_args(argv)

    cfg = dict(CONFIG, codigos=dict(CONFIG["codigos"]))
    for clave, valor in [("origen", a.origen), ("destino", a.destino), ("unidades", a.unidades),
                         ("patron", a.patron), ("filtro", a.filtro), ("minCobertura", a.min_cobertura)]:
        if valor is not None:
            cfg[clave] = valor
    for par in a.codigos or []:
        u, c = par.split("=")
        cfg["codigos"][u] = int(c)
    return cfg


def main(argv=None) -> int:
    cfg = leer_argumentos(argv)
    os.makedirs(cfg["destino"], exist_ok=True)
    filasDias, filasArch = [], []

    for k, unidad in enumerate(cfg["unidades"]):
        archivos = sorted(glob.glob(os.path.join(cfg["origen"], unidad, cfg["patron"].format(unidad=unidad))))
        print(f"\n== {unidad}: {len(archivos)} archivo(s) en {os.path.join(cfg['origen'], unidad)}")
        if not archivos:
            continue
        codigo = cfg["codigos"].get(unidad, k + 1)
        carpeta = os.path.join(cfg["destino"], unidad.lower())
        os.makedirs(carpeta, exist_ok=True)

        serie, infos, dup = serie_unidad(archivos)
        for info in infos:
            filasArch.append({"unidad": unidad, **info})
        print(f"   duplicados quitados: {dup['duplicados']} (con valores distintos: {dup['conflictos']})")

        for dia in pd.to_datetime(sorted(set(serie.index.normalize()))):
            datos, cal = libro_dia(serie, dia, cfg)
            escrito = cal["segundos_con_registro"] > 0 and cal["cobertura_pct"] >= cfg["minCobertura"]
            nombre = f"Libro_RPF_{dia:%Y%m%d}_{unidad}.csv"
            if escrito:
                escribir_libro(os.path.join(carpeta, nombre), codigo, cfg["filtro"], datos)
            filasDias.append({"unidad": unidad, "fecha": f"{dia:%Y-%m-%d}",
                              "archivo": nombre if escrito else "", **cal})
            print(f"   {dia:%Y-%m-%d}  cobertura {cal['cobertura_pct']:6.2f} %  "
                  f"P/f validos {cal['segundos_P_y_f_validos']:5d} s  P=0 {cal['segundos_parada_P0']:5d} s"
                  + ("" if escrito else "  -> NO se escribe (cobertura minima)"))

    if filasDias:
        pd.DataFrame(filasDias).to_csv(os.path.join(cfg["destino"], "reporte_dias.csv"), index=False)
        pd.DataFrame(filasArch).to_csv(os.path.join(cfg["destino"], "reporte_archivos.csv"), index=False)
        print(f"\nListo: {sum(1 for f in filasDias if f['archivo'])} Libro_RPF en {cfg['destino']}")
    else:
        print("\nNo se encontro ningun archivo.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
