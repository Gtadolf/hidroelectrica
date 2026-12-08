function rutaSlx = crear_modelo_estandar_coes()
%CREAR_MODELO_ESTANDAR_COES Construye por script el Modelo Estandar del
%   COES (PR-21, Anexo 3, numeral 2.2, Figura A3.2) y lo guarda como
%   modelos/Modelo_Estandar_COES.slx.
%
%   Uso:   >> cd modelos; crear_modelo_estandar_coes
%
%   Por que por script y no a mano: el .slx queda reproducible (si se
%   borra o corrompe, se regenera igual) y el propio script documenta
%   bloque por bloque lo que hay dentro.
%
%   DIAGRAMA (Figura A3.2 del PR-21 / lamina 19 de la Metodologia 2017):
%
%     fn ──(+)──Δf──[Banda muerta]──[1/R]──ΔP──(+)──[1/(1+sT)]──[Sat]──► P'
%     f  ──(−)┘                                Pref┘   (IC=Cinicial)
%
%   Ecuacion (lamina 16 de la Metodologia):  T·dP/dt + P = Pref + Δf/R
%   con Δf = fn − f. Signo: si la frecuencia CAE (f < fn) entonces Δf > 0
%   y la unidad SUBE potencia — es la respuesta fisica de la RPF.
%
%   VARIABLES que el modelo lee del workspace al simular (no tiene
%   valores propios, a proposito: asi nunca simula con un valor "oculto"):
%
%     f_in      [N x 2]  matriz [tiempo(s), frecuencia(Hz)] — entrada
%     fn        [Hz]     frecuencia nominal (60 en el SEIN)
%     BM        [Hz]     banda muerta (se aplica simetrica: ±BM)
%     R         [Hz/MW]  inversa de la ganancia; R = %E·fn/(100·PEf)
%     Pref      [MW]     potencia de referencia (consigna)
%     T         [s]      constante de tiempo
%     Cinicial  [MW]     condicion inicial de P en t=0
%     Pmax_lim  [MW]     Max(PEf, Pmax registrada)
%     Pmin_lim  [MW]     Min(PMT, Pmin registrada)
%     Tfin      [s]      tiempo final de simulacion
%
%   SALIDA: variable 'P_sim' (vector columna, 1 muestra/segundo, en MW),
%   accesible como simOut.get('P_sim') o simOut.P_sim.
%
%   Ver tambien: parametros_estandar_coes.m, probar_modelo_estandar.m

    nombre  = 'Modelo_Estandar_COES';
    carpeta = fileparts(mfilename('fullpath'));
    rutaSlx = fullfile(carpeta, [nombre '.slx']);

    % Si ya esta abierto en memoria, cerrarlo sin guardar para reconstruirlo
    if bdIsLoaded(nombre)
        close_system(nombre, 0);
    end
    if exist(rutaSlx, 'file')
        delete(rutaSlx);
    end

    new_system(nombre);
    mdl = nombre;

    %% Configuracion del solver
    % Paso fijo (ode4, 0.1 s): reproducible y suficiente para T >= ~1 s.
    % Los registros P-F son de 1 muestra/s; la salida se guarda cada 1 s.
    set_param(mdl, ...
        'SolverType', 'Fixed-step', ...
        'Solver',     'ode4', ...
        'FixedStep',  '0.1', ...
        'StartTime',  '0', ...
        'StopTime',   'Tfin', ...
        'ReturnWorkspaceOutputs', 'on', ...   % sim() devuelve un SimulationOutput
        'SaveTime',   'on', ...
        'TimeSaveName', 'tout');

    %% Bloques — fila principal (de izquierda a derecha)
    y = 100;   % altura de la fila principal en el lienzo

    add_block('simulink/Sources/Constant', [mdl '/fn'], ...
        'Value', 'fn', 'Position', [30 y-15 80 y+15]);

    add_block('simulink/Sources/From Workspace', [mdl '/f (frecuencia medida)'], ...
        'VariableName', 'f_in', ...
        'Interpolate', 'on', ...
        'OutputAfterFinalValue', 'Holding final value', ...
        'Position', [20 y+50 110 y+80]);

    add_block('simulink/Math Operations/Sum', [mdl '/Delta_f'], ...
        'Inputs', '+-', 'IconShape', 'rectangular', ...
        'Position', [150 y-12 174 y+12]);

    add_block('simulink/Discontinuities/Dead Zone', [mdl '/Banda muerta'], ...
        'LowerValue', '-BM', 'UpperValue', 'BM', ...
        'Position', [215 y-20 265 y+20]);

    add_block('simulink/Math Operations/Gain', [mdl '/1//R'], ...
        'Gain', '1/R', ...
        'Position', [305 y-20 355 y+20]);

    add_block('simulink/Sources/Constant', [mdl '/Pref'], ...
        'Value', 'Pref', 'Position', [370 y+60 420 y+90]);

    add_block('simulink/Math Operations/Sum', [mdl '/Suma_Pref'], ...
        'Inputs', '++', 'IconShape', 'rectangular', ...
        'Position', [440 y-12 464 y+12]);

    % 1/(1+sT) con condicion inicial: se arma con un integrador para poder
    % fijar P(0) = Cinicial (un Transfer Fcn normal arranca siempre en 0).
    sub = [mdl '/1//(1+sT)'];
    add_block('simulink/Ports & Subsystems/Subsystem', sub, ...
        'Position', [505 y-25 585 y+25]);
    construir_primer_orden(sub);

    add_block('simulink/Discontinuities/Saturation', [mdl '/Saturacion'], ...
        'UpperLimit', 'Pmax_lim', 'LowerLimit', 'Pmin_lim', ...
        'Position', [625 y-20 675 y+20]);

    add_block('simulink/Sinks/To Workspace', [mdl '/P_sim'], ...
        'VariableName', 'P_sim', ...
        'SaveFormat', 'Array', ...
        'SampleTime', '1', ...          % 1 muestra/s, igual que los registros
        'Position', [730 y-15 800 y+15]);

    add_block('simulink/Sinks/Scope', [mdl '/Scope'], ...
        'Position', [730 y+40 760 y+70]);

    %% Conexiones
    add_line(mdl, 'fn/1',                      'Delta_f/1', 'autorouting', 'on');
    add_line(mdl, 'f (frecuencia medida)/1',   'Delta_f/2', 'autorouting', 'on');
    add_line(mdl, 'Delta_f/1',                 'Banda muerta/1');
    add_line(mdl, 'Banda muerta/1',            '1//R/1');
    add_line(mdl, '1//R/1',                    'Suma_Pref/1');
    add_line(mdl, 'Pref/1',                    'Suma_Pref/2', 'autorouting', 'on');
    add_line(mdl, 'Suma_Pref/1',               '1//(1+sT)/1');
    add_line(mdl, '1//(1+sT)/1',               'Saturacion/1');
    add_line(mdl, 'Saturacion/1',              'P_sim/1');
    add_line(mdl, 'Saturacion/1',              'Scope/1', 'autorouting', 'on');

    %% Nota visible en el lienzo
    nota = Simulink.Annotation(mdl, sprintf([ ...
        'Modelo Estandar COES - PR-21 Anexo 3, Fig. A3.2\n' ...
        'T dP/dt + P = Pref + DeadZone(fn - f, BM) / R\n' ...
        'Variables de workspace: f_in, fn, BM, R, Pref, T, Cinicial, Pmax_lim, Pmin_lim, Tfin\n' ...
        'Generado por crear_modelo_estandar_coes.m - no editar a mano']));
    nota.Position = [20 220 620 290];

    save_system(mdl, rutaSlx);
    close_system(mdl, 0);
    fprintf('Modelo creado: %s\n', rutaSlx);
end


function construir_primer_orden(sub)
%CONSTRUIR_PRIMER_ORDEN Rellena el subsistema con  dP/dt = (u - P)/T,
%   integrador con condicion inicial Cinicial. Equivale a 1/(1+sT).

    % El subsistema nuevo trae In1 -> Out1 conectados; se borra esa linea
    delete_line(sub, 'In1/1', 'Out1/1');
    set_param([sub '/In1'],  'Position', [20 43 50 57]);
    set_param([sub '/Out1'], 'Position', [400 43 430 57]);

    add_block('simulink/Math Operations/Sum', [sub '/Error'], ...
        'Inputs', '+-', 'IconShape', 'rectangular', 'Position', [90 38 114 62]);
    add_block('simulink/Math Operations/Gain', [sub '/1//T'], ...
        'Gain', '1/T', 'Position', [150 30 200 70]);
    add_block('simulink/Continuous/Integrator', [sub '/Integrador'], ...
        'InitialCondition', 'Cinicial', 'Position', [250 30 290 70]);

    add_line(sub, 'In1/1',        'Error/1');
    add_line(sub, 'Error/1',      '1//T/1');
    add_line(sub, '1//T/1',       'Integrador/1');
    add_line(sub, 'Integrador/1', 'Out1/1');
    add_line(sub, 'Integrador/1', 'Error/2', 'autorouting', 'on');   % realimentacion
end
