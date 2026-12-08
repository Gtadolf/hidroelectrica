# G1 con los parámetros del correo Andritz 2018 (perfil por defecto)
#python analizar_tramos.py --modelo carhuac --datos datos_curated/carhuac/g1 --pef 10 --pmt 1

# G1 con los ajustes de la puesta en servicio (PES, regulador PI de potencia)
python analizar_tramos.py --modelo carhuac --perfil pes --datos datos_curated/carhuac/g1 --pef 10 --pmt 1

# G2
#python analizar_tramos.py --modelo carhuac --unidad 2 --datos datos_curated/carhuac/g2 --pef 10 --pmt 1