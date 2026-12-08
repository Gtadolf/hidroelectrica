function rutaCsv = generar_datos_prueba()
%GENERAR_DATOS_PRUEBA Crea un Libro_RPF SINTETICO cuya potencia SI responde
%   a la frecuencia, generado con el propio Modelo Estandar a partir de
%   parametros CONOCIDOS + ruido de medicion.
%
%   Para que sirve: los CSV de ejemplo de datos_CentralX traen potencia que
%   es ruido puro (no responde a f), asi que todos dan R2 ~ 0. Con este
%   archivo se puede comprobar de punta a punta que main.m estima bien los
%   parametros y calcula %RPNS/INC con valores conocidos.
%
%   Salida: datos_CentralX/Libro_RPF_0201_1_sintetico.csv  (Filtro=1, 301 s)
%
%   Parametros "reales" usados (comparar con lo que estima main.m):
%     701: %E=4.0  BM=33 mHz  T=25 s  Pref=150 MW  -> responde bien, cumple
%     702: %E=8.0  BM=20 mHz  T=60 s  Pref=140 MW  -> responde lento/debil
%     703: %E=60   BM=45 mHz  T=40 s  Pref=160 MW  -> casi no regula (R2 bajo)

    carpetaModelos  = fileparts(mfilename('fullpath'));
    carpetaProyecto = fileparts(carpetaModelos);
    addpath(carpetaModelos, carpetaProyecto);
    cfg = config_modelo();

    mdl = cfg.modeloSimulink;
    if ~exist(fullfile(carpetaModelos, [mdl '.slx']), 'file')
        crear_modelo_estandar_coes();
    end

    rng(21);                                   % reproducible
    n = 301;  t = (0:n-1)';
    % Frecuencia: oscilaciones lentas de ±0.08 Hz (salen de la banda muerta) + ruido
    f = cfg.fn + 0.07*sin(2*pi*t/140) + 0.035*sin(2*pi*t/47 + 1) + 0.004*randn(n, 1);

    unidades = struct( ...
        'codigo', {701, 702, 703}, ...
        'E',      {4.0, 8.0, 60}, ...
        'BM',     {0.033, 0.020, 0.045}, ...
        'T',      {25, 60, 40}, ...
        'Pref',   {150, 140, 160});

    load_system(mdl);
    limpiar = onCleanup(@() close_system(mdl, 0));

    PF = zeros(n, 2*numel(unidades));
    for i = 1:numel(unidades)
        un  = unidades(i);
        PEf = cfg.PEf(i);
        par = struct('f_in', [t f], 'fn', cfg.fn, 'BM', un.BM, ...
            'R', un.E * cfg.fn / (100 * PEf), 'T', un.T, ...
            'Pref', un.Pref, 'Cinicial', un.Pref, ...
            'Pmax_lim', PEf, 'Pmin_lim', cfg.PMT(i), 'Tfin', t(end));
        in = Simulink.SimulationInput(mdl);
        for c = fieldnames(par)'
            in = in.setVariable(c{1}, par.(c{1}));
        end
        out = sim(in, 'ShowProgress', 'off');
        P   = out.get('P_sim');
        P   = P(:) + 0.15 * randn(n, 1);          % ruido de medicion
        PF(:, 2*i-1) = P;
        PF(:, 2*i)   = f + 0.002 * randn(n, 1);   % cada unidad mide su f
    end

    rutaCsv = fullfile(cfg.rutaDatos, 'Libro_RPF_0201_1_sintetico.csv');
    fid = fopen(rutaCsv, 'w');
    cods = [unidades.codigo];
    fprintf(fid, 'Codigos%s\n', sprintf(',%d,%d', [cods; cods]));
    fprintf(fid, 'Filtro/Hora,1,36000%s\n', repmat(',0,0', 1, numel(cods) - 1));
    fprintf(fid, 'Consistencia\n');
    fmt = ['%d' repmat(',%.4f', 1, size(PF, 2)) '\n'];
    fprintf(fid, fmt, [t PF]');
    fclose(fid);
    fprintf('Datos sinteticos: %s\n', rutaCsv);
end
