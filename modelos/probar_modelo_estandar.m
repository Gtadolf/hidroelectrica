%% probar_modelo_estandar.m — Evalua UNA unidad de UN archivo y lo grafica
%
%   Usa exactamente la misma logica que main.m (u.evaluar_unidad), pero
%   para un solo caso y con graficos, para entender que hace cada paso:
%     - P medida vs P del modelo (condiciones iniciales y estimadas)
%     - frecuencia medida y banda muerta estimada
%     - respuesta al escalon fn - dfmax y aporte dP0 en t = TAp
%
%   Editar 'archivo' y 'unidad' abajo. Ejecutar:  >> probar_modelo_estandar

clear; close all;

carpetaModelos  = fileparts(mfilename('fullpath'));
carpetaProyecto = fileparts(carpetaModelos);
addpath(carpetaModelos, carpetaProyecto);

cfg = config_modelo();
u   = utils();

%% --- Caso a evaluar ----------------------------------------------------------
archivo = fullfile(cfg.rutaDatos, 'Libro_RPF_0201_1_sintetico.csv');  % ver generar_datos_prueba.m
unidad  = 1;                                                          % posicion del equipo en el CSV

if ~exist(archivo, 'file')
    generar_datos_prueba();
end

datos = u.cargar_libro_rpf(archivo);
u.validar_configuracion(datos, cfg);
tipoFiltro = datos.tipoOriginal(1);
assert(ismember(tipoFiltro, [1 2 3]), 'El archivo tiene Filtro=%g: no hay ventana que evaluar.', tipoFiltro);
n   = min(cfg.filtros(tipoFiltro).ventana, datos.nMuestras);
urs = u.info_urs(datos, unidad, n, cfg);
P   = datos.P(1:n, unidad);
f   = datos.F(1:n, unidad);

%% --- Evaluacion ----------------------------------------------------------------
cierre = u.abrir_modelo(cfg);

% Solo condiciones iniciales (sin estimar), para comparar
cfgSin = cfg;  cfgSin.estimacion.activar = false;
res0 = u.evaluar_unidad(P, f, cfgSin, unidad, urs);

% Con estimacion de parametros (lo que hace main.m)
res = u.evaluar_unidad(P, f, cfg, unidad, urs);

clear cierre

fprintf('\n%s | unidad %d (codigo %d) | Filtro=%d, %d s\n', ...
    datos.archivo, unidad, datos.codigos(unidad), tipoFiltro, n);
fprintf('                 BM[mHz]   %%E      T[s]    Pref[MW]  Cini[MW]   R2\n');
fprintf('  inicial     %9.1f %7.2f %8.1f %10.2f %9.2f %7.3f\n', res0.par.BM*1000, ...
    res0.pctE, res0.par.T, res0.par.Pref, res0.par.Cinicial, res0.R2);
fprintf('  estimado    %9.1f %7.2f %8.1f %10.2f %9.2f %7.3f\n', res.par.BM*1000, ...
    res.pctE, res.par.T, res.par.Pref, res.par.Cinicial, res.R2);
fprintf('  Escalon %.4f Hz: dP0(modelo)=%.2f MW, dP0(usado)=%.2f MW, RA=%.2f MW\n', ...
    res.dfmax, res.dP0modelo, res.dP0, res.RA);
fprintf('  %%RPNS = %.2f %%   INC = %.4f\n', res.RPNS, res.INC);

%% --- Graficos ----------------------------------------------------------------
figure('Name', 'Modelo Estandar COES', 'Position', [100 100 900 650]);

subplot(3,1,1);
plot(res.tiempo, P, 'Color', [0.6 0.6 0.6]); hold on;
plot(res.tiempo, res0.Psim, '--', 'LineWidth', 1);
plot(res.tiempo, res.Psim, 'LineWidth', 1.5);
ylabel('P [MW]'); grid on;
legend('Medida', sprintf('Inicial (R^2=%.2f)', res0.R2), ...
    sprintf('Estimada (R^2=%.2f)', res.R2), 'Location', 'best');
title(sprintf('Unidad %d: potencia medida vs. modelo estandar', datos.codigos(unidad)));

subplot(3,1,2);
plot(res.tiempo, f); hold on;
yline(cfg.fn + [-1 1] * res.par.BM, ':r');
ylim(cfg.fn + [-1 1] * max([abs(f - cfg.fn); res.par.BM]) * 1.1);
ylabel('f [Hz]'); grid on; title('Frecuencia medida y banda muerta estimada (rojo)');

subplot(3,1,3);
plot(res.tEsc, res.Pesc - res.par.Pref, 'LineWidth', 1.5); hold on;
yline(res.RA, '--', 'RA'); xline(cfg.TAp, ':', 'TAp');
plot(cfg.TAp, res.dP0modelo, 'o', 'MarkerFaceColor', 'auto');
xlabel('t [s]'); ylabel('\DeltaP [MW]'); grid on;
title(sprintf('Escalon de %.3f Hz:  \\DeltaP_0 = %.2f MW,  %%RPNS = %.1f,  INC = %.3f', ...
    res.dfmax, res.dP0, res.RPNS, res.INC));
