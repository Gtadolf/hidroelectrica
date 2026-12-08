%% main.m — Evaluacion RPF (PR-21, estado normal) con el Modelo Estandar del COES
%
%   Punto de entrada UNICO. Ejecutar con:  >> main
%
%   Por cada Libro_RPF_*.csv y por cada unidad:
%     1. Lee el Filtro que asigno el CDA (B2) y decide si se evalua.
%     2. Estima los parametros del Modelo Estandar (Fig. A3.2) con P-F medidos.
%     3. R2 entre P medida y P del modelo; si R2 < 0.7, dP = 0.
%     4. Escalon fn - dfmax; aporte dP0 en t = TAp; %RPNS e INC.
%     5. Guarda el .mat oficial [tiempo, potencia del modelo] y una fila del resumen.
%
%   Configuracion: config_modelo.m.  Logica: utils.m.  Modelo: modelos/.

clc; clear; close all;

cfg = config_modelo();
u   = utils();

if ~exist(cfg.rutaSalida, 'dir'); mkdir(cfg.rutaSalida); end
marcaTiempo = char(datetime('now', 'Format', 'yyyyMMdd_HHmmss'));
diary(fullfile(cfg.rutaSalida, ['log_' marcaTiempo '.txt']));
cierreDiary = onCleanup(@() diary('off'));    % se cierra aunque haya un error

fprintf('Evaluacion PR-21 con %s | %%RA=%.1f  BM=%.3f Hz  TAp=%d s  umbral R2=%.2f\n\n', ...
    u.modelo_activo(cfg), cfg.RA, cfg.BM, cfg.TAp, cfg.umbralR2);

%% 1. Archivos de entrada
archivos = dir(fullfile(cfg.rutaDatos, 'Libro_RPF_*.csv'));
if isempty(archivos)
    error('No se encontraron archivos "Libro_RPF_*.csv" en %s', cfg.rutaDatos);
end
fprintf('%d archivo(s) en %s\n\n', numel(archivos), cfg.rutaDatos);

%% 2. Modelo Simulink (se abre una sola vez para todo el lote)
cierreModelo = u.abrir_modelo(cfg);

filas    = {};    % se concatena una sola vez al final
contador = struct('evaluadas', 0, 'r2Bajo', 0, 'noEvaluable', 0, ...
                  'noOperativa', 0, 'error', 0, 'archivosOmitidos', 0);

%% 3. Procesar cada archivo
for k = 1:numel(archivos)
    archivo = fullfile(archivos(k).folder, archivos(k).name);
    fprintf('--> [%d/%d] %s\n', k, numel(archivos), archivos(k).name);

    try
        datos = u.cargar_libro_rpf(archivo);
        u.validar_configuracion(datos, cfg);
    catch ME
        warning('    [!] %s Se omite el archivo.', ME.message);
        contador.archivosOmitidos = contador.archivosOmitidos + 1;
        continue
    end

    nUnid      = numel(datos.codigos);
    tipoFiltro = datos.tipoOriginal(1);   % B2: el CDA ya clasifico el periodo

    % --- Filtro 4: el CDA no encontro periodo evaluable -> INC = 0 (Anexo 3, 4.f)
    if tipoFiltro == 4
        fprintf('    Filtro=4: sin periodo evaluable. RPNS=0, INC=0.\n');
        for i = 1:nUnid
            filas{end+1} = u.fila_resultado(datos, cfg, i, 'NO_EVALUABLE', 4, [], []); %#ok<SAGROW>
        end
        contador.noEvaluable = contador.noEvaluable + nUnid;
        continue
    end

    if ~ismember(tipoFiltro, [1 2 3 5])
        warning('    [!] Filtro=%g no reconocido. Se omite el archivo.', tipoFiltro);
        contador.archivosOmitidos = contador.archivosOmitidos + 1;
        continue
    end

    estado = u.validar_unidades(datos, cfg);

    % --- Filtro 5 (o todo en cero): periodo evaluable pero la central no opero
    if tipoFiltro == 5 || ~estado.operativo
        fprintf('    Filtro=%d: central no operativa. No se simula.\n', tipoFiltro);
        for i = 1:nUnid
            filas{end+1} = u.fila_resultado(datos, cfg, i, 'NO_OPERATIVO', 5, [], []); %#ok<SAGROW>
        end
        contador.noOperativa = contador.noOperativa + nUnid;
        continue
    end

    % --- Filtro 1/2/3: ventana de 5 o 4 minutos
    n = min(cfg.filtros(tipoFiltro).ventana, datos.nMuestras);
    fprintf('    Filtro=%d -> ventana de %d s\n', tipoFiltro, n);

    for i = 1:nUnid
        codigo = datos.codigos(i);
        urs    = u.info_urs(datos, i, n, cfg);

        if ~estado.estadosUnidad(i)
            fprintf('    [%d] no opero en la ventana.\n', codigo);
            filas{end+1} = u.fila_resultado(datos, cfg, i, 'NO_OPERATIVO', 5, [], urs); %#ok<SAGROW>
            contador.noOperativa = contador.noOperativa + 1;
            continue
        end

        chequeo = estado.porEquipo(i, tipoFiltro);   % informativo: contraste con el CDA
        try
            res = u.evaluar_unidad(datos.P(1:n, i), datos.F(1:n, i), cfg, i, urs);
            u.guardar_salida_mat(res.tiempo, res.Psim, archivo, codigo, cfg.rutaSalida);
        catch ME
            warning('    [!] [%d] Error en el modelo: %s', codigo, ME.message);
            filas{end+1} = u.fila_resultado(datos, cfg, i, 'ERROR_MODELO', 6, [], urs); %#ok<SAGROW>
            contador.error = contador.error + 1;
            continue
        end

        if res.R2 >= cfg.umbralR2
            estadoTexto = 'EVALUADO';
            contador.evaluadas = contador.evaluadas + 1;
        else
            estadoTexto = 'R2_BAJO';
            contador.r2Bajo = contador.r2Bajo + 1;
        end

        fprintf(['    [%d] R2=%.3f  %%E=%.2f  BM=%.1f mHz  T=%.1f s  Pref=%.2f MW' ...
                 '  | dP0=%.2f MW  RA=%.2f MW  RPNS=%.1f%%  INC=%.3f  %s%s%s\n'], ...
            codigo, res.R2, res.pctE, res.par.BM*1000, res.par.T, res.par.Pref, ...
            res.dP0, res.RA, res.RPNS, res.INC, estadoTexto, ...
            ternario(urs.esURS, sprintf('  URS(AGC=%d)', urs.condAGC), ''), ...
            ternario(~chequeo.cumple, '  [filtro propio no cumple]', ''));

        filas{end+1} = u.fila_resultado(datos, cfg, i, estadoTexto, tipoFiltro, res, urs); %#ok<SAGROW>
    end
end

clear cierreModelo   % sale de Fast Restart y cierra el .slx

%% 4. Exportar
if isempty(filas)
    warning('Ningun archivo produjo un resultado; no se exporta nada.');
else
    resultados = vertcat(filas{:});
    destino = u.exportar_resultados(resultados, cfg.rutaSalida);
    fprintf('\nResumen guardado en %s\n', destino);
end

fprintf(['\n---- Fin: %d archivo(s) | unidades: %d evaluadas, %d con R2 bajo, ' ...
         '%d no evaluables, %d no operativas, %d con error | %d archivo(s) omitido(s) ----\n'], ...
    numel(archivos), contador.evaluadas, contador.r2Bajo, contador.noEvaluable, ...
    contador.noOperativa, contador.error, contador.archivosOmitidos);

clear cierreDiary


function s = ternario(cond, a, b)
    if cond, s = a; else, s = b; end
end
