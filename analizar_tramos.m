%% analizar_tramos.m — Ajuste del Modelo Estandar COES por tramos de 5 minutos
%
%   Para cada Libro_RPF_*.csv de cfg.rutaDatos:
%     1. Divide los registros en tramos consecutivos de 5 min (301 muestras).
%        Un archivo de 301 muestras = 1 tramo; uno de 1 hora = 12 tramos.
%     2. En cada tramo y unidad ajusta BM, R(%E), T, Pref, Cinicial con el
%        mismo flujo que main.m (u.evaluar_unidad) y calcula R2.
%     3. Diagnostico extra: correlacion maxima P-f con desfase de 0 a 60 s.
%        Si es ~0, la potencia NO responde a la frecuencia y ningun ajuste
%        puede dar un R2 alto (no es culpa del modelo).
%     4. Graficos por archivo (series + boxplot) y un resumen de todos.
%
%   Salidas en resultados/analisis_tramos/:
%     <archivo>.png            series medida/modelo + boxplot del error por unidad
%     resumen_archivos.png     boxplots de R2, %E, T, BM por archivo
%     tramos.csv               una fila por archivo x tramo x unidad
%
%   Ejecutar:  >> analizar_tramos

clear; close all;

cfg = config_modelo();
u   = utils();

LARGO_TRAMO = 301;    % 5 min a 1 muestra/s (igual que la ventana del Filtro 1)
PASO_TRAMO  = 300;    % tramos consecutivos (comparten solo el segundo de borde)
MAX_DESFASE = 60;     % [s] para el diagnostico de correlacion P-f

carpetaSalida = fullfile(cfg.rutaSalida, 'analisis_tramos');
if strcmpi(cfg.tipoModelo, 'carhuac')     % no mezclar resultados de los dos modelos
    carpetaSalida = [carpetaSalida '_carhuac_' cfg.carhuac.perfil];
end
fprintf('Modelo: %s\n', u.modelo_activo(cfg));
if ~exist(carpetaSalida, 'dir'); mkdir(carpetaSalida); end

archivos = dir(fullfile(cfg.rutaDatos, 'Libro_RPF_*.csv'));
cierre   = u.abrir_modelo(cfg);

filas = {};
casos = struct('nombre', {}, 'codigos', {}, 'tramos', {}, 'motivo', {});

for k = 1:numel(archivos)
    nombre = erase(archivos(k).name, '.csv');
    datos  = u.cargar_libro_rpf(fullfile(archivos(k).folder, archivos(k).name));
    u.validar_configuracion(datos, cfg);
    fprintf('\n== %s  (Filtro CDA=%d, %d muestras)\n', nombre, datos.tipoOriginal(1), datos.nMuestras);

    caso = struct('nombre', nombre, 'codigos', datos.codigos, 'tramos', [], 'motivo', '');

    if datos.nMuestras < LARGO_TRAMO
        caso.motivo = sprintf('Solo %d muestras (< 5 min)', datos.nMuestras);
        casos(end+1) = caso; fprintf('   %s\n', caso.motivo); %#ok<SAGROW>
        continue
    end
    if ~any(datos.P(:) ~= 0)
        caso.motivo = sprintf('Sin datos: P = 0 en todo el archivo (Filtro CDA = %d)', datos.tipoOriginal(1));
        casos(end+1) = caso; fprintf('   %s\n', caso.motivo); %#ok<SAGROW>
        continue
    end

    inicios = 1:PASO_TRAMO:(datos.nMuestras - LARGO_TRAMO + 1);
    tramos  = struct('inicio', {}, 'i', {}, 'res', {}, 'corrMax', {}, 'desfase', {});

    for t0 = inicios
        idx = t0:(t0 + LARGO_TRAMO - 1);
        for i = 1:numel(datos.codigos)
            P = datos.P(idx, i);
            f = datos.F(idx, i);
            if all(P == 0 | isnan(P))
                continue                       % unidad parada en este tramo
            end
            if any(isnan(P)) || any(isnan(f))
                continue                       % celdas vacias (datos curados con huecos)
            end

            % info_urs mira las n primeras filas: se le pasa el tramo recortado
            dTramo = datos;  dTramo.auxiliares = datos.auxiliares(idx, :);
            urs = u.info_urs(dTramo, i, LARGO_TRAMO, cfg);

            res = u.evaluar_unidad(P, f, cfg, i, urs);
            [cmax, lag] = correlacion_desfasada(P, f, MAX_DESFASE);

            tramos(end+1) = struct('inicio', t0, 'i', i, 'res', res, ...
                                   'corrMax', cmax, 'desfase', lag); %#ok<SAGROW>

            fprintf('   tramo %4d-%4d s  [%d]  R2=%.3f  %%E=%7.2f  BM=%5.1f mHz  T=%6.1f s  Pref=%7.2f  | corr P-f max=%.2f (desfase %d s)\n', ...
                t0-1, t0-1+LARGO_TRAMO-1, datos.codigos(i), res.R2, res.pctE, ...
                res.par.BM*1000, res.par.T, res.par.Pref, cmax, lag);

            filas{end+1} = table(string(nombre), datos.tipoOriginal(1), t0-1, datos.codigos(i), ...
                res.R2, res.pctE, res.par.BM*1000, res.par.T, res.par.Pref, res.par.Cinicial, ...
                res.dP0modelo, res.RA, res.RPNS, res.INC, cmax, lag, urs.esURS && urs.regulando, ...
                'VariableNames', {'Archivo', 'FiltroCDA', 'Inicio_s', 'Codigo', 'R2', ...
                'Estatismo_pct', 'BM_mHz', 'T_s', 'Pref_MW', 'Cinicial_MW', 'DeltaP0_MW', ...
                'RA_MW', 'RPNS_pct', 'INC', 'CorrPF_max', 'Desfase_s', 'PrefFijoAGC'}); %#ok<SAGROW>
        end
    end
    caso.tramos = tramos;
    casos(end+1) = caso; %#ok<SAGROW>
end

clear cierre

%% --- Tabla de tramos -----------------------------------------------------------
resultados = vertcat(filas{:});
writetable(resultados, fullfile(carpetaSalida, 'tramos.csv'));

%% --- Grafico por archivo ---------------------------------------------------------
for c = casos
    fig = figure('Visible', 'off', 'Position', [50 50 1300 800], 'Color', 'w');
    tl  = tiledlayout(fig, 3, 3, 'TileSpacing', 'compact', 'Padding', 'compact');
    title(tl, strrep(c.nombre, '_', '\_'), 'FontWeight', 'bold');

    if isempty(c.tramos)
        nexttile(tl, [3 3]); axis off;
        text(0.5, 0.5, c.motivo, 'HorizontalAlignment', 'center', 'FontSize', 14);
        exportgraphics(fig, fullfile(carpetaSalida, [c.nombre '.png']));
        close(fig);  continue
    end

    nU = numel(c.codigos);
    errores = [];  grupos = strings(0);
    for i = 1:min(nU, 3)
        sel = c.tramos([c.tramos.i] == i);
        ax = nexttile(tl, i, [2 1]);   % columnas 1-3, filas 1-2: series de tiempo
        hold(ax, 'on'); grid(ax, 'on');
        if isempty(sel)
            title(ax, sprintf('%d: no opero', c.codigos(i)));  continue
        end
        for s = sel
            t = s.inicio - 1 + s.res.tiempo;
            plot(ax, t, s.res.P,    'Color', [0.65 0.65 0.65]);
            plot(ax, t, s.res.Psim, 'Color', [0.85 0.33 0.10], 'LineWidth', 1.4);
            errores = [errores; s.res.P - s.res.Psim]; %#ok<AGROW>
            grupos  = [grupos; repmat(string(c.codigos(i)), numel(s.res.P), 1)]; %#ok<AGROW>
        end
        R2s = [sel.res];  R2s = [R2s.R2];
        title(ax, sprintf('Unidad %d   R^2 = %s', c.codigos(i), formato_lista(R2s)));
        xlabel(ax, 't [s]'); ylabel(ax, 'P [MW]');
        if i == 1, legend(ax, 'Medida', 'Modelo', 'Location', 'best'); end
    end

    % Boxplot del error del ajuste, una caja por unidad
    ax = nexttile(tl, 7, [1 2]);
    boxchart(ax, categorical(grupos), errores, 'MarkerStyle', '.');
    yline(ax, 0, ':'); grid(ax, 'on');
    ylabel(ax, 'P_{medida} - P_{modelo} [MW]'); xlabel(ax, 'Unidad');
    title(ax, 'Error del ajuste por unidad (boxplot)');

    % Tabla de parametros
    ax = nexttile(tl, 9); axis(ax, 'off');
    lineas = {'Unidad  R2     %E      BM    T     corrPF'};
    for s = c.tramos
        lineas{end+1} = sprintf('%d  %5.2f %7.1f %5.1f %5.1f  %5.2f', c.codigos(s.i), ...
            s.res.R2, s.res.pctE, s.res.par.BM*1000, s.res.par.T, s.corrMax); %#ok<SAGROW>
    end
    text(ax, 0, 1, lineas, 'VerticalAlignment', 'top', 'FontName', 'Consolas', 'FontSize', 9);
    title(ax, 'Parametros estimados (BM mHz, T s)');

    exportgraphics(fig, fullfile(carpetaSalida, [c.nombre '.png']));
    close(fig);
end

%% --- Resumen: boxplots por archivo -------------------------------------------------
fig = figure('Visible', 'off', 'Position', [50 50 1300 800], 'Color', 'w');
tl  = tiledlayout(fig, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
title(tl, sprintf('Ajuste del Modelo Estandar COES por tramos de 5 min (%d tramos-unidad)', height(resultados)), ...
    'FontWeight', 'bold');
catArch = categorical(strrep(resultados.Archivo, 'Libro_RPF_', ''));
metricas = {'R2', 'R^2';  'Estatismo_pct', '%E [%]';  'T_s', 'T [s]';  'BM_mHz', 'BM [mHz]'};
for m = 1:size(metricas, 1)
    ax = nexttile(tl);
    y  = resultados.(metricas{m, 1});
    boxchart(ax, catArch, y, 'MarkerStyle', 'none'); hold(ax, 'on');
    swarmchart(ax, catArch, y, 18, 'filled', 'MarkerFaceAlpha', 0.6);
    grid(ax, 'on'); ylabel(ax, metricas{m, 2}); title(ax, metricas{m, 2});
    if m == 1
        yline(ax, cfg.umbralR2, '--r', sprintf('umbral %.1f', cfg.umbralR2));
        ylim(ax, [0 1]);
    end
    if m == 2, set(ax, 'YScale', 'log'); end   % %E va de 0.5 a 500: escala log
    xtickangle(ax, 20); ax.TickLabelInterpreter = 'none';
end
exportgraphics(fig, fullfile(carpetaSalida, 'resumen_archivos.png'));
close(fig);

fprintf('\nGraficos y tabla en %s\n', carpetaSalida);


%% ============================================================================
function [cmax, lag] = correlacion_desfasada(P, f, maxLag)
% Mayor |correlacion| entre P(t) y -f(t - d), d = 0..maxLag.
% Signo: la RPF sube P cuando f baja, por eso se usa -f.
    cmax = 0;  lag = 0;
    for d = 0:maxLag
        a = P(1+d:end);  b = -f(1:end-d);
        if std(a) == 0 || std(b) == 0, continue, end
        r = corrcoef(a, b);
        if r(1, 2) > cmax
            cmax = r(1, 2);  lag = d;
        end
    end
end

function s = formato_lista(v)
    if isscalar(v)
        s = sprintf('%.3f', v);
    else
        s = sprintf('%.2f (mediana de %d)', median(v), numel(v));
    end
end
