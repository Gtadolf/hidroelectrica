function cfg = config_modelo()
%CONFIG_MODELO Unico archivo a editar antes de correr main.m.
%
%   Configurado para evaluar con el MODELO ESTANDAR DEL COES
%   (PR-21, Anexo 3, numeral 2.2, Figura A3.2), guardado en
%   modelos/Modelo_Estandar_COES.slx.
%
%   TODO al adaptar a una central nueva:
%     - cfg.rutaDatos: carpeta con los Libro_RPF_*.csv de esa central
%     - cfg.PEf / cfg.PMT: uno por unidad, en el MISMO orden en que
%       aparecen los codigos en los CSV "Libro_RPF"
%     - Revisar los valores normativos (BM, TAp, %RA) contra el PR-21
%       vigente y lo que comunique el COES — ver comentarios abajo.

    % Las rutas se arman desde la carpeta de ESTE archivo, no desde pwd:
    % asi main.m funciona aunque se ejecute desde otra carpeta.
    raiz = fileparts(mfilename('fullpath'));

    cfg = struct();

    %% Rutas y modelo
    cfg.rutaDatos      = fullfile(raiz, 'datos_CentralX');
    cfg.rutaSalida     = fullfile(raiz, 'resultados');
    cfg.rutaModelos    = fullfile(raiz, 'modelos');
    cfg.modeloSimulink = 'Modelo_Estandar_COES';   % .slx dentro de rutaModelos

    %% Modelo a evaluar
    %   'estandar' -> Modelo Estandar COES (Fig. A3.2); estima BM, R, T, Pref, Cinicial
    %   'carhuac'  -> Modelo_Carhuac_NoLineal.slx con parametros DECLARADOS (sin ajuste)
    cfg.tipoModelo = 'estandar';
    cfg.carhuac = struct( ...
        'perfil', 'andritz2018', ...   % 'andritz2018' (HYGOV, correo Andritz) | 'pes' (PI de potencia)
        'unidad', 1);                  % 1 = G1, 2 = G2 (tabla de puesta en servicio)
    % Se puede agregar cualquier parametro de parametros_modelo_carhuac.m, p. ej.:
    %   cfg.carhuac.Tw = 2.5;   cfg.carhuac.Rperm = 0.075;

    %% Normativa PR-21
    cfg.fn        = 60;     % [Hz]  frecuencia nominal del SEIN
    cfg.Estatismo = 5;      % [%]   estatismo normativo %En (Anexo 3, 1.1) y valor inicial de la estimacion
    cfg.RA        = 3.5;    % [%]   %RA: reserva primaria asignada (valor fijo COES)
    cfg.BM        = 0.05;   % [Hz]  banda muerta normativa BMn.
                            %       OJO: la Metodologia 2017 usa 0.05 Hz; el PR-21
                            %       vigente (numeral 8.1.c) dice ±0.030 Hz. Confirmar
                            %       con el COES: afecta filtros, escalon y la estimacion.
    cfg.umbralR2  = 0.7;    % [-]   Anexo 3, 4.a: si R2 < 0.7 el aporte dP se toma = 0
    cfg.TAp       = 30;     % [s]   Tiempo de Aporte para RPF (lo define el COES por estudio;
                            %       la Metodologia usa 30 s)
    cfg.mINC      = 0.434;  % [-]   constante "m" de INC (Anexo 3, 4.e; aplicacion final)

    %% Unidad de Regulacion Secundaria (URS / AGC)
    %   true   -> el Libro_RPF trae pares [Consigna_MW, StatusAGC] por unidad
    %   false  -> central sin AGC
    %   'auto' -> se detecta por archivo: es URS si trae esas columnas extra
    %   Si la unidad estuvo con AGC=1 toda la ventana, Pref NO se estima:
    %   se fija en el SetPoint promedio y RA = %RA x SetPointprom (Anexo 3, 4.b.ii).
    cfg.esURS = 'auto';

    %% Datos tecnicos por unidad — TODO: ajustar por central
    % Valores de EJEMPLO (3 unidades genericas, codigos 701/702/703).
    cfg.PEf = [200.0, 200.0, 200.0];   % Potencia Efectiva por unidad [MW] (PR-20)
    cfg.PMT = [100.0, 100.0, 100.0];   % Potencia Minima Tecnica por unidad [MW]

    %% Estimacion de parametros del Modelo Estandar
    % Equivale a lo que la Metodologia hace con Simulink Design Optimization:
    % ajustar BM, R, T, Pref y Cinicial para que P' se parezca a P medida.
    cfg.estimacion = struct( ...
        'activar',         true, ...       % false = simular solo con valores iniciales
        'T0',              10, ...         % [s]  T inicial (Metodologia)
        'BM',              [0, 0.10], ...  % [Hz] rango permitido para BM
        'Estatismo',       [0.5, 500], ... % [%]  rango para %E (define el rango de R)
        'T',               [0.5, 300], ... % [s]  rango para T
        'maxEvaluaciones', 300);           % tope de simulaciones por unidad

    %% Umbrales de los filtros 1/2/3 (Anexo 3, 1.3.d y 1.3.e)
    % ventana = muestras (1 muestra/s): 5 min -> 301, 4 min -> 241
    cfg.filtros = struct( ...
        'filtro',  {1,   2,   3  }, ...
        'ventana', {301, 241, 241}, ...
        'umbral',  {0.20, 0.20, 0.15} ...
    );
end
