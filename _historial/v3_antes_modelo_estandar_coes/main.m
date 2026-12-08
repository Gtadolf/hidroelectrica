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

    % tipoFiltro = B2 del Libro_RPF (fila "Filtro/Hora", primer equipo):
    % el CDA ya clasifica el archivo ANTES de que lo evaluemos. 1/2/3 =
    % periodo evaluable (simular normal); 4 = CDA no encontro periodo
    % evaluable (datos en 0, no es una medicion real); 5 = SI hubo periodo
    % evaluable pero la central no opero (P=0 real). 4 y 5 generan datos
    % identicos (todo en 0) y por eso NO se pueden distinguir solo mirando
    % estado.operativo — hay que leer tipoFiltro explicitamente.
    tipoFiltro = datos.tipoOriginal(1);

    if tipoFiltro == 4
        fprintf('    [!] Filtro=4 (CDA): no se encontro periodo evaluable. Se omite la simulacion.\n');
        filas{end+1} = u.fila_filtro_no_evaluable(datos, cfg); %#ok<AGROW>
        continue
    end

    if tipoFiltro == 5 || ~estado.operativo
        fprintf('    [!] Central no operativa en el periodo evaluable. Se omite la simulacion.\n');
        filas{end+1} = u.fila_no_operativo(datos, cfg, estado); %#ok<AGROW>
        continue
    end

    % PRUEBA 1 (correlacion): usa P/F reales medidos.
    % preparar_entradas/sim/evaluar_pr21 son la "caja negra" del Modelo
    % Propio de la central (ver "Donde termina la caja negra" en
    % README.md) — un error aqui es responsabilidad del agente, no de
    % COES. Se atrapa para que un modelo con bugs no tumbe el resto del
    % lote, y queda trazable en el reporte (Filtro=6, ver fila_error_modelo).
    try
        entradas = u.preparar_entradas(datos, cfg, 1, 'Estados', estado.estadosUnidad);
        simOut   = sim(cfg.modeloSimulink, 'SrcWorkspace', 'current'); %#ok<NASGU>
        metricas = u.evaluar_pr21(simOut, entradas, cfg, datos);
    catch ME
        warning(['    [!] Error en el Modelo Propio (caja negra) en %s: %s\n' ...
                 '        Responsabilidad del agente -- se omite este archivo.'], ...
                 archivos(k).name, ME.message);
        filas{end+1} = u.fila_error_modelo(datos, cfg); %#ok<AGROW>
        continue
    end

    % Formato de salida OFICIAL (references/Plantilla_Informe de Sustento.docx):
    % un .mat por archivo con [tiempo, potencia de salida del modelo].
    u.guardar_salida_mat(metricas.tiempoSerie, metricas.potenciaSerie, ...
        archivos(k).name, cfg.rutaSalida);

    fprintf('    R2 = %.3f', metricas.R2);

    % PRUEBA 2 (escalon): solo si la correlacion supera el umbral. Misma
    % caja negra que arriba (preparar_entradas/sim/evaluar_escalon); si
    % falla, la prueba 1 ya es valida, asi que NO se omite el archivo
    % completo -- solo se reporta sin RPNS/INC (construir_fila ya cubre
    % ese caso con su propio centinela).
    if metricas.R2 > cfg.umbralR2
        try
            entradasEsc = u.preparar_entradas(datos, cfg, 2, 'Estados', estado.estadosUnidad, ...
                'P0Referencia', entradas.P0);
            simOut2     = sim(cfg.modeloSimulink, 'SrcWorkspace', 'current'); %#ok<NASGU>
            metricas    = u.evaluar_escalon(simOut2, entradasEsc, cfg, metricas);
            fprintf(' | RPNS = %.2f%% | INC = %.3f', metricas.RPNS, metricas.INC);
        catch ME
            fprintf(' | error en la prueba de escalon (caja negra)');
            warning(['    [!] Error en el Modelo Propio (caja negra, prueba de ' ...
                     'escalon) en %s: %s\n        Responsabilidad del agente -- ' ...
                     'se reporta solo la prueba de correlacion.'], ...
                     archivos(k).name, ME.message);
        end
    else
        % Filtro 1/2/3 (periodo evaluable segun CDA) pero R2 no supera el
        % umbral: regla de negocio, no se evalua la prueba de escalon y se
        % reporta RPNS=100/INC=1 por defecto (ver el guard en construir_fila).
        fprintf(' | R2 <= %.2f (Filtro=%d): no se evalua escalon, RPNS=100/INC=1 por defecto', ...
            cfg.umbralR2, tipoFiltro);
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
