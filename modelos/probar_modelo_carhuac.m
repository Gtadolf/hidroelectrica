%% probar_modelo_carhuac.m — Verifica el modelo no lineal de C.H. Carhuac
%
%   Compara dos juegos de parametros (ver parametros_modelo_carhuac.m):
%     'andritz2018'  HYGOV con los parametros del correo de Andritz (31/10/2018)
%     'pes'          PI de potencia (DCO Fig. 4) con los ajustes de la puesta en servicio
%
%   1) Regimen permanente: con f = 60 Hz constante, P no debe moverse.
%   2) Escalones de frecuencia de 10 min (como la prueba de estatismo del
%      PES, pag. 38-39: ~5 min por escalon): dP final, sobrepaso y tiempo
%      de establecimiento (banda de +-5 % del cambio).
%   3) Ventanas reales de 5 min de G1 (datos_curated), simuladas con la
%      frecuencia MEDIDA y sin ajustar parametros: R2 contra la P medida.
%
%   Ejecutar:  >> cd modelos; probar_modelo_carhuac

clear; close all;
carpeta = fileparts(mfilename('fullpath'));
raiz    = fileparts(carpeta);
addpath(carpeta, raiz);

mdl = 'Modelo_Carhuac_NoLineal';
if ~exist(fullfile(carpeta, [mdl '.slx']), 'file'), crear_modelo_carhuac(); end
load_system(mdl);
cierre = onCleanup(@() close_system(mdl, 0));

perfiles = {'andritz2018', 'pes'};
nombres  = {'HYGOV (correo Andritz 2018)', 'PI potencia (DCO + PES)'};

for k = 1:2
    pc = parametros_modelo_carhuac(5, 60, 'perfil', perfiles{k});
    fprintf('%-28s At=%.3f qNL=%.3f Tw=%.2f s Tg=%.2f s VEL=%g s | estatismo equivalente en P = %.2f %%\n', ...
        nombres{k}, pc.At, pc.qNL, pc.Tw, pc.Tg, pc.VELop, 100*pc.estatismoEquivalente);
end

%% 1) Regimen permanente
fprintf('\n1) Regimen permanente (7 MW, 60 Hz, 120 s):\n');
t = (0:120)';
for k = 1:2
    r = simular(mdl, perfiles{k}, 7, [t, 60*ones(size(t))]);
    fprintf('   %-28s deriva max = %.1e MW  (apertura %.1f %%)\n', nombres{k}, max(abs(r.P - 7)), 100*r.g(1));
end

%% 2) Escalones de frecuencia de 10 min
fprintf('\n2) Escalones de frecuencia desde 5 MW (10 min):\n');
fprintf('   %-28s %-7s %-10s %-10s %-10s %-10s\n', '', 'f [Hz]', 'dP final', 'dP PES', 'sobrepaso', 't 5 % [s]');
t  = (0:600)';
fe = [59.8 60.2 59.4 60.6];
medidoPES = [+0.68 -0.61 +2.05 -1.96];      % [PES 10.2.19], frecuencia de red equivalente
figure('Name', 'Escalones de frecuencia', 'Position', [80 80 1100 650]);
for j = 1:numel(fe)
    f = 60*ones(size(t));  f(t >= 10) = fe(j);
    subplot(2, 2, j); hold on; grid on;
    for k = 1:2
        r  = simular(mdl, perfiles{k}, 5, [t, f]);
        dP = r.P - 5;  dPf = dP(end);
        sobre = max(0, max(sign(dPf)*dP) / abs(dPf) - 1) * 100;
        fuera = find(abs(dP - dPf) > 0.05*abs(dPf), 1, 'last');
        tEst  = t(fuera) - 10;
        fprintf('   %-28s %-7.1f %+-10.3f %+-10.2f %-10.0f %-10.0f\n', nombres{k}, fe(j), dPf, ...
            medidoPES(j), sobre, tEst);
        plot(t, r.P, 'LineWidth', 1.4, 'DisplayName', nombres{k});
    end
    yline(5 + medidoPES(j), ':k', 'medido PES', 'HandleVisibility', 'off');
    xlabel('t [s]'); ylabel('P [MW]'); title(sprintf('Escalon a %.1f Hz en t = 10 s', fe(j)));
    if j == 1, legend('Location', 'best'); end
end

%% 3) Ventanas reales de G1, sin ajuste
archivos = dir(fullfile(raiz, 'datos_curated', 'carhuac', 'g1', 'Libro_RPF_*.csv'));
if isempty(archivos)
    fprintf('\n3) No hay archivos en datos_curated/carhuac/g1 (correr curated.py): se omite.\n');
    return
end
u = utils();
ventanas = [];                      % [archivo, inicio, std(f)]
for a = 1:numel(archivos)
    d = u.cargar_libro_rpf(fullfile(archivos(a).folder, archivos(a).name));
    P = d.P(:, 1);  F = d.F(:, 1);
    for i0 = 1:300:(numel(P) - 300)
        idx = i0:i0+300;
        if any(isnan(P(idx))) || any(isnan(F(idx))) || min(P(idx)) < 2, continue, end
        ventanas(end+1, :) = [a, i0, std(F(idx))]; %#ok<SAGROW>
    end
end
ventanas = sortrows(ventanas, -3);
ventanas = ventanas(1:min(8, end), :);   % las 8 con mas variacion de frecuencia

fprintf('\n3) Ventanas reales de G1 (las de mayor variacion de f), sin ajuste de parametros:\n');
fprintf('   %-32s %-10s %-12s %-12s\n', 'archivo / hora', 'std f', 'R2 HYGOV', 'R2 PI-PES');
R2 = zeros(size(ventanas, 1), 2);
figure('Name', 'Ventanas reales G1', 'Position', [120 60 1200 800]);
for v = 1:size(ventanas, 1)
    d = u.cargar_libro_rpf(fullfile(archivos(ventanas(v, 1)).folder, archivos(ventanas(v, 1)).name));
    idx = ventanas(v, 2) + (0:300);  tv = (0:300)';
    P = d.P(idx, 1);  F = d.F(idx, 1);
    subplot(4, 2, v); plot(tv, P, 'Color', [0.6 0.6 0.6], 'DisplayName', 'Medida'); hold on; grid on;
    for k = 1:2
        r = simular(mdl, perfiles{k}, P(1), [tv, F]);
        c = corrcoef(P, r.P);  R2(v, k) = c(1, 2)^2;
        plot(tv, r.P, 'LineWidth', 1.2, 'DisplayName', sprintf('%s R^2=%.2f', perfiles{k}, R2(v, k)));
    end
    [~, nom] = fileparts(archivos(ventanas(v, 1)).name);
    hora = char(seconds(ventanas(v, 2) - 1), 'hh:mm');
    fprintf('   %-32s %-10.3f %-12.3f %-12.3f\n', [nom(11:end) '  ' hora], ventanas(v, 3), R2(v, 1), R2(v, 2));
    title(sprintf('%s %s', strrep(nom(11:end), '_', ' '), hora)); legend('Location', 'best', 'FontSize', 7);
end
fprintf('   %-32s %-10s %-12.3f %-12.3f\n', 'MEDIANA', '', median(R2(:, 1)), median(R2(:, 2)));


function r = simular(mdl, perfil, P0, f_in)
    pc = parametros_modelo_carhuac(P0, f_in(:, 2), 'perfil', perfil);
    in = Simulink.SimulationInput(mdl);
    in = in.setVariable('pc', pc);
    in = in.setVariable('f_in', f_in);
    in = in.setVariable('Tfin', f_in(end, 1));
    out = sim(in, 'ShowProgress', 'off');
    r = struct('P', out.get('P_sim'), 'g', out.get('g_sim'), 'gref', out.get('gref_sim'));
end
