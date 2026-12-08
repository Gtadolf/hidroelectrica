function cfg = config_modelo()
%CONFIG_MODELO Unico archivo a editar antes de correr main.m para una central.
%
%   TODO al adaptar a una central nueva:
%     - cfg.rutaDatos / cfg.rutaSalida si cambia la ubicacion
%     - cfg.modeloSimulink: nombre del .slx (sin extension) de esa central
%     - cfg.PminX / cfg.PmaxX: uno por unidad, en el mismo orden que
%       aparecen los codigos en los CSV "Libro_RPF" (ver cargar_libro_rpf.m)
%     - cfg.RA: valor fijo de ajuste de regulacion (COES lo define; a la
%       fecha 3.5, igual al usado por el validador Python del proyecto)

    cfg = struct();

    %% Rutas
    cfg.rutaDatos      = fullfile(pwd, 'datos_CentralX');
    cfg.rutaSalida     = fullfile(pwd, 'resultados');
    cfg.modeloSimulink = 'Modelo_CentralX_v2022a';   % TODO: nombre del .slx de esta central (EJEMPLO)

    %% Normativa PR-21
    cfg.Estatismo = 5;      % [%] estatismo normativo
    cfg.RA        = 3.5;    % ajuste de regulacion — valor fijo (COES)
    cfg.BM        = 0.05;   % [Hz] banda muerta normativa (50 mHz)
    cfg.umbralR2  = 0.6;    % umbral de correlacion para pasar a la prueba de escalon

    %% Datos tecnicos por unidad — TODO: ajustar por central
    % El orden debe coincidir con el orden de codigos en los CSV de entrada.
    % Valores de EJEMPLO (3 unidades genericas) — reemplazar por los reales.
    cfg.PminX = [100.0, 100.0, 100.0];   % Pmin por unidad [MW]
    cfg.PmaxX = [200.0, 200.0, 200.0];   % Pmax por unidad [MW]

    %% Umbrales de los filtros 1/2/3 (iguales para todas las centrales,
    % replican validador/diagnostico_filtros.py del proyecto Python)
    cfg.filtros = struct( ...
        'filtro',  {1,   2,   3  }, ...
        'ventana', {301, 241, 241}, ...
        'umbral',  {0.20, 0.20, 0.15} ...
    );
end
