%% main.m — Orquestador estandar del Modelo Propio PR-21
%
%   Punto de entrada UNICO. Ejecutar con:  >> main
%
%   Reemplaza el patron actual (un script monolitico distinto por central)
%   por una estructura config / orquestacion / logica, igual a la que usa
%   el validador Python de COES (config.py / main.py / scripts/).
%
%   Para adaptar esto a una central nueva, se edita config_modelo.m
%   (rutas, RA, Pmin/Pmax por unidad, nombre del .slx) y utils.m (la
%   logica que dependa del .slx especifico de esa central — ver la
%   seccion "FUNCIONES DE EJEMPLO" dentro de utils.m). Este archivo no
%   deberia necesitar cambios.

clc; clear; close all;

if ~exist('resultados', 'dir'); mkdir('resultados'); end
diary(fullfile('resultados', ['log_' datestr(now, 'yyyymmdd_HHMMSS') '.txt']));

%% 0. Funciones auxiliares (todas viven en utils.m, un solo archivo)
u = utils();

%% 1. Configuracion — unico punto editable antes de correr
cfg = config_modelo();

%% 2. Descubrir archivos de entrada
archivos = dir(fullfile(cfg.rutaDatos, 'Libro_RPF_*.csv'));
if isempty(archivos)
    error('No se encontraron archivos "Libro_RPF_*.csv" en %s', cfg.rutaDatos);
end
fprintf('%d archivo(s) encontrado(s) en %s\n\n', numel(archivos), cfg.rutaDatos);

% Se acumula en un cell y se concatena una sola vez al final (mas eficiente
% que crecer una table() fila por fila, y evita ademas un problema de
% vertcat contra table() vacia presente en Octave/tablicious).
filas = {};

%% 3. Procesar cada archivo (un caso = una ventana candidata del Centro de Despacho)
for k = 1:numel(archivos)
    archivo = fullfile(archivos(k).folder, archivos(k).name);
    fprintf('--> [%d/%d] %s\n', k, numel(archivos), archivos(k).name);

    try
        datos = u.cargar_libro_rpf(archivo);
    catch ME
        warning('    [!] Error leyendo el archivo: %s. Se omite.', ME.message);
        continue   % un CSV mal formado no debe tumbar el resto del lote
    end

    estado = u.validar_unidades(datos, cfg);
    if ~estado.operativo
        fprintf('    [!] Todas las unidades en 0 (fuera de servicio). Se omite la simulacion.\n');
        filas{end+1} = u.fila_no_operativo(datos, cfg, estado); %#ok<AGROW>
        continue
    end

    % PRUEBA 1 (correlacion): usa P/F reales medidos
    entradas = u.preparar_entradas(datos, cfg, 1, 'Estados', estado.estadosUnidad);
    simOut   = sim(cfg.modeloSimulink, 'SrcWorkspace', 'current'); %#ok<NASGU>
    metricas = u.evaluar_pr21(simOut, entradas, cfg, datos);

    % Formato de salida OFICIAL (references/Plantilla_Informe de Sustento.docx):
    % un .mat por archivo con [tiempo, potencia de salida del modelo].
    u.guardar_salida_mat(metricas.tiempoSerie, metricas.potenciaSerie, ...
        archivos(k).name, cfg.rutaSalida);

    fprintf('    R2 = %.3f', metricas.R2);

    % PRUEBA 2 (escalon): solo si la correlacion supera el umbral
    if metricas.R2 > cfg.umbralR2
        entradasEsc = u.preparar_entradas(datos, cfg, 2, 'Estados', estado.estadosUnidad, ...
            'P0Referencia', entradas.P0);
        simOut2     = sim(cfg.modeloSimulink, 'SrcWorkspace', 'current'); %#ok<NASGU>
        metricas    = u.evaluar_escalon(simOut2, entradasEsc, cfg, metricas);
        fprintf(' | RPNS = %.2f%% | INC = %.3f', metricas.RPNS, metricas.INC);
    else
        fprintf(' | R2 <= %.2f, no se evalua RPNS/INC', cfg.umbralR2);
    end
    fprintf('\n');

    filas{end+1} = u.construir_fila(datos, cfg, metricas); %#ok<AGROW>
end

%% 4. Exportar y cerrar
if isempty(filas)
    warning('Ningun archivo produjo un resultado; no se exporta nada.');
else
    resultados = vertcat(filas{:});
    u.exportar_resultados(resultados, cfg.rutaSalida);
end
fprintf('\n-------------- Finalizo: %d archivo(s) procesado(s) --------------\n', numel(archivos));
diary off
