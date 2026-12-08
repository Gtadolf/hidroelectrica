function rutaSlx = crear_modelo_carhuac()
%CREAR_MODELO_CARHUAC Construye por script el modelo NO LINEAL con tuberia
%   NO ELASTICA (columna de agua rigida) de una unidad de C.H. Carhuac y lo
%   guarda como modelos/Modelo_Carhuac_NoLineal.slx.
%
%   Uso:   >> cd modelos; crear_modelo_carhuac
%
%   Bases: 825775-DCO-10-0001 (Andritz) y Munoz-Hernandez et al. (2013),
%   cap. 4. Parametros en parametros_modelo_carhuac.m.
%
%   DIAGRAMA (todo en pu salvo la salida P_sim en MW):
%
%     f_in ─[1/fn]─ w ─┬─►┌──────────────┐ gref ┌────────────┐ g ┌──────────────────┐ Pm ─[Pbase]─► P_sim [MW]
%                      │  │ REGULADOR    ├─────►│ SERVOMOTOR ├──►│ TURBINA+TUBERIA  ├──┬─►
%                      │  │ (Fig. 4 DCO) │      │ (Fig. 3)   │   │ (Fig. 1 DCO =    │  │
%                      │  └──────▲───────┘      └────────────┘   │  Fig. 4.9 libro) │  │
%                      │         │ Pelec = Pm (unidad en red)    └────────▲─────────┘  │
%                      │         └─────────────────────────────────────── │ ──────────┘
%                      └──────────────────────────────────────────────────┘ (dn = w - 1)
%
%   REGULADOR (control de potencia, bP = 1):
%     e  = DZ(1 - w, db1)/RP + bP*(Pref - Pf),   Pf = Pelec/(1 + s*Tt)
%     u  = Kp*e + (1/Ti)*integral(Kp*e) [limitado umin..umax] + KF*Pref
%          + TD*s/(1 + s*Tf)*(1 - w)
%     gref = lin(u)                     (potencia demandada -> apertura)
%
%   SERVOMOTOR Y LAZO DE POSICIONAMIENTO:
%     v = Kpos*(gref - g)/(1 + s*Tp), con tiempo muerto Tm,
%         limitada a [-1/VELcl, +1/VELop]  (velocidad de cierre / apertura)
%     g = integral(v), limitada a [gmin, gmax]; juego db2
%
%   TURBINA Y TUBERIA NO ELASTICA (no lineal):
%     G  = Geff(g)                      (apertura efectiva, tabla de puesta en servicio)
%     h  = (q/G)^2                      (q = G*sqrt(h))
%     Tw*dq/dt = 1 - h - fp*q^2         (columna de agua rigida, h0 = 1 pu)
%     Pm = At*h*(q - qNL) - Dt*G*(w - 1)
%
%   No se incluye la inercia del rotor (DCO 1.2): con la unidad
%   sincronizada al SEIN la velocidad la impone la red (w = f/fn medida),
%   que es la condicion de las pruebas de RPF del PR-21.
%
%   VARIABLES DE WORKSPACE (misma interfaz que Modelo_Estandar_COES.slx):
%     f_in  [N x 2]  [tiempo(s), frecuencia(Hz)]
%     Tfin  [s]      tiempo final
%     pc    struct   de parametros_modelo_carhuac.m
%   SALIDAS (1 muestra/s): P_sim [MW], g_sim (apertura), q_sim (caudal pu),
%                          h_sim (salto pu), gref_sim (consigna de apertura)

    nombre  = 'Modelo_Carhuac_NoLineal';
    carpeta = fileparts(mfilename('fullpath'));
    rutaSlx = fullfile(carpeta, [nombre '.slx']);
    if bdIsLoaded(nombre), close_system(nombre, 0); end
    if exist(rutaSlx, 'file'), delete(rutaSlx); end

    new_system(nombre);
    mdl = nombre;
    set_param(mdl, 'SolverType', 'Fixed-step', 'Solver', 'ode4', 'FixedStep', '0.01', ...
        'StartTime', '0', 'StopTime', 'Tfin', 'ReturnWorkspaceOutputs', 'on', ...
        'SaveTime', 'on', 'TimeSaveName', 'tout');

    %% ---------------- Nivel superior ----------------
    add_block('simulink/Sources/From Workspace', [mdl '/f (frecuencia medida)'], ...
        'VariableName', 'f_in', 'Interpolate', 'on', ...
        'OutputAfterFinalValue', 'Holding final value', 'Position', [20 135 120 165]);
    add_block('simulink/Math Operations/Gain', [mdl '/1//fn'], ...
        'Gain', '1/pc.fn', 'Position', [160 130 210 170]);

    hyg = [mdl '/Regulador HYGOV (Andritz 2018)'];
    add_block('simulink/Ports & Subsystems/Subsystem', hyg, 'Position', [280 20 420 90]);
    construir_regulador_hygov(hyg);

    reg = [mdl '/Regulador PI potencia (Fig. 4 DCO)'];
    add_block('simulink/Ports & Subsystems/Subsystem', reg, 'Position', [280 140 420 240]);
    construir_regulador(reg);

    % Selector: pc.tipoReg = 1 -> HYGOV (correo Andritz), 2 -> PI de potencia (DCO Fig. 4 + PES)
    add_block('simulink/Sources/Constant', [mdl '/tipoReg'], 'Value', 'pc.tipoReg', ...
        'Position', [300 105 340 125]);
    add_block('simulink/Signal Routing/Switch', [mdl '/Selector regulador'], ...
        'Criteria', 'u2 > Threshold', 'Threshold', '1.5', 'Position', [440 95 470 145]);

    srv = [mdl '/Servomotor (Fig. 3 DCO)'];
    add_block('simulink/Ports & Subsystems/Subsystem', srv, 'Position', [480 130 600 190]);
    construir_servomotor(srv);

    tur = [mdl '/Turbina y tuberia no elastica (Fig. 1 DCO)'];
    add_block('simulink/Ports & Subsystems/Subsystem', tur, 'Position', [670 110 830 230]);
    construir_turbina(tur);

    add_block('simulink/Math Operations/Gain', [mdl '/Pbase'], ...
        'Gain', 'pc.Pbase', 'Position', [900 120 950 160]);

    salidas = {'P_sim', [1010 125 1070 155]; 'g_sim', [1010 285 1070 315]; ...
               'q_sim', [1010 335 1070 365]; 'h_sim', [1010 385 1070 415]; ...
               'gref_sim', [1010 235 1070 265]};
    for k = 1:size(salidas, 1)
        add_block('simulink/Sinks/To Workspace', [mdl '/' salidas{k, 1}], ...
            'VariableName', salidas{k, 1}, 'SaveFormat', 'Array', 'SampleTime', '1', ...
            'Position', salidas{k, 2});
    end
    add_block('simulink/Sinks/Scope', [mdl '/Scope P'], 'Position', [1010 175 1040 205]);

    lineas = {
        'f (frecuencia medida)/1', '1//fn/1'
        '1//fn/1', 'Regulador HYGOV (Andritz 2018)/1'
        '1//fn/1', 'Regulador PI potencia (Fig. 4 DCO)/1'
        '1//fn/1', 'Turbina y tuberia no elastica (Fig. 1 DCO)/2'
        'Regulador PI potencia (Fig. 4 DCO)/1', 'Selector regulador/1'
        'tipoReg/1', 'Selector regulador/2'
        'Regulador HYGOV (Andritz 2018)/1', 'Selector regulador/3'
        'Selector regulador/1', 'Servomotor (Fig. 3 DCO)/1'
        'Selector regulador/1', 'gref_sim/1'
        'Servomotor (Fig. 3 DCO)/1', 'Turbina y tuberia no elastica (Fig. 1 DCO)/1'
        'Servomotor (Fig. 3 DCO)/1', 'g_sim/1'
        'Turbina y tuberia no elastica (Fig. 1 DCO)/1', 'Pbase/1'
        'Turbina y tuberia no elastica (Fig. 1 DCO)/1', 'Regulador PI potencia (Fig. 4 DCO)/2'
        'Turbina y tuberia no elastica (Fig. 1 DCO)/2', 'q_sim/1'
        'Turbina y tuberia no elastica (Fig. 1 DCO)/3', 'h_sim/1'
        'Pbase/1', 'P_sim/1'
        'Pbase/1', 'Scope P/1'};
    conectar(mdl, lineas);

    nota = Simulink.Annotation(mdl, sprintf([ ...
        'Modelo no lineal C.H. Carhuac - tuberia NO elastica (columna rigida)\n' ...
        'Turbina: q = G*sqrt(h);  Tw dq/dt = 1 - h - fp q^2;  Pm = At h (q - qNL) - Dt G dw\n' ...
        'Fuentes: Andritz 825775-DCO-10-0001 / -80-0005;  Munoz-Hernandez et al. 2013, cap. 4\n' ...
        'Workspace: f_in, Tfin, pc (parametros_modelo_carhuac.m).  Generado por crear_modelo_carhuac.m']));
    nota.Position = [20 300 640 370];

    save_system(mdl, rutaSlx);
    close_system(mdl, 0);
    fprintf('Modelo creado: %s\n', rutaSlx);
end


%% ===========================================================================
function construir_regulador_hygov(sub)
% Regulador IEEE HYGOV (parametros del correo de Andritz, 31/10/2018).
% Entrada: w (pu).  Salida: c = consigna de apertura (pu).
%   dw = DZ(w - 1, db1)                          (banda muerta del PES; HYGOV no la trae)
%   e  = Pref_g - dw - R*c                       (R = estatismo permanente, sobre la apertura)
%   ef = e/(1 + s*Tf)                            (Tf = 0 -> sin filtro)
%   c  = ef/r + integral(ef)/(r*Tr)              (= (1 + s*Tr)/(r*Tr*s): estatismo transitorio)
%        limitado a [gmin, gmax]
    preparar(sub, {'w'}, {'c'});
    b = @(tipo, nom, pos, varargin) add_block(tipo, [sub '/' nom], 'Position', pos, varargin{:});

    b('simulink/Sources/Constant', 'wn', [40 90 70 110], 'Value', '1');
    b('simulink/Math Operations/Sum', 'w - 1', [100 30 120 50], 'Inputs', '+-', 'IconShape', 'rectangular');
    bm = [sub '/Banda muerta db1'];
    add_block('simulink/Ports & Subsystems/Subsystem', bm, 'Position', [150 20 200 60]);
    construir_banda_muerta(bm);
    b('simulink/Sources/Constant', 'Pref_g', [150 90 200 110], 'Value', 'pc.Prefg');
    b('simulink/Math Operations/Sum', 'e', [240 30 260 110], 'Inputs', '-+-', 'IconShape', 'rectangular');

    % Filtro 1/(1+s*Tf). Con Tf = 0 el lazo c -> R -> e -> 1/r -> c seria
    % algebraico; se usa Tf minimo de 20 ms (despreciable frente a Tr, Tg, Tw).
    ff = [sub '/Filtro 1//(1+sTf)'];
    add_block('simulink/Ports & Subsystems/Subsystem', ff, 'Position', [290 100 360 140]);
    construir_primer_orden(ff, 'max(pc.TfH, 0.02)', '0');

    b('simulink/Math Operations/Gain', '1//r', [460 30 500 70], 'Gain', '1/pc.rtemp');
    b('simulink/Math Operations/Gain', '1//(r Tr)', [460 110 510 150], 'Gain', '1/(pc.rtemp*pc.Tr)');
    b('simulink/Continuous/Integrator', 'Integral', [540 110 580 150], ...
        'InitialCondition', 'pc.c0', 'LimitOutput', 'on', ...
        'UpperSaturationLimit', 'pc.gmax', 'LowerSaturationLimit', 'pc.gmin');
    b('simulink/Math Operations/Sum', 'Suma PI', [610 40 630 140], 'Inputs', '++', 'IconShape', 'rectangular');
    b('simulink/Discontinuities/Saturation', 'gmin..gmax', [660 70 700 110], ...
        'UpperLimit', 'pc.gmax', 'LowerLimit', 'pc.gmin');
    b('simulink/Math Operations/Gain', 'R', [500 220 540 260], 'Gain', 'pc.Rperm');

    conectar(sub, {
        'w/1', 'w - 1/1'
        'wn/1', 'w - 1/2'
        'w - 1/1', 'Banda muerta db1/1'
        'Banda muerta db1/1', 'e/1'
        'Pref_g/1', 'e/2'
        'R/1', 'e/3'
        'e/1', 'Filtro 1//(1+sTf)/1'
        'Filtro 1//(1+sTf)/1', '1//r/1'
        'Filtro 1//(1+sTf)/1', '1//(r Tr)/1'
        '1//(r Tr)/1', 'Integral/1'
        '1//r/1', 'Suma PI/1'
        'Integral/1', 'Suma PI/2'
        'Suma PI/1', 'gmin..gmax/1'
        'gmin..gmax/1', 'c/1'
        'gmin..gmax/1', 'R/1'});
end


%% ===========================================================================
function construir_regulador(sub)
% Entradas: 1 = w (pu), 2 = Pelec (pu).  Salida: gref (pu).
    preparar(sub, {'w', 'Pelec'}, {'gref'});

    b = @(tipo, nom, pos, varargin) add_block(tipo, [sub '/' nom], 'Position', pos, varargin{:});
    b('simulink/Sources/Constant', 'wref', [40 30 70 50], 'Value', '1');
    b('simulink/Math Operations/Sum', 'Error w', [110 40 130 60], 'Inputs', '+-', 'IconShape', 'rectangular');
    % Banda muerta: y = (|x| > db1) * (x - dbResta*sign(x)*db1)
    bm = [sub '/Banda muerta db1'];
    add_block('simulink/Ports & Subsystems/Subsystem', bm, 'Position', [165 30 215 70]);
    construir_banda_muerta(bm);
    b('simulink/Math Operations/Gain', '1//RP', [250 30 300 70], 'Gain', '1/pc.RP');

    % Medida de potencia filtrada 1/(1+s*Tt)
    f1 = [sub '/Filtro Pelec 1//(1+sTt)'];
    add_block('simulink/Ports & Subsystems/Subsystem', f1, 'Position', [110 150 190 190]);
    construir_primer_orden(f1, 'pc.Tt', 'pc.P0');
    b('simulink/Sources/Constant', 'Pref', [110 230 160 250], 'Value', 'pc.Pref');
    b('simulink/Math Operations/Sum', 'Pref - Pf', [230 160 250 180], 'Inputs', '-+', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Gain', 'bP', [280 150 320 190], 'Gain', 'pc.bP');

    b('simulink/Math Operations/Sum', 'Error e', [350 40 370 60], 'Inputs', '++', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Gain', 'Kp', [400 30 440 70], 'Gain', 'pc.Kp');
    % PI paralelo (PIserie = 0): integral(e)/Ti;  PI serie (PIserie = 1): integral(Kp*e)/Ti
    b('simulink/Math Operations/Gain', '1//Ti', [470 100 510 140], 'Gain', '(pc.PIserie*pc.Kp + 1 - pc.PIserie)/pc.Ti');
    b('simulink/Continuous/Integrator', 'Integral (antiwindup)', [540 100 580 140], ...
        'InitialCondition', 'pc.xI0', 'LimitOutput', 'on', ...
        'UpperSaturationLimit', 'pc.umax', 'LowerSaturationLimit', 'pc.umin');
    b('simulink/Math Operations/Gain', 'KF', [470 220 510 260], 'Gain', 'pc.KF');

    % Derivada sobre la velocidad: TD*s/(1+s*Tf)*(1-w), sin pico inicial
    b('simulink/Math Operations/Sum', 'D: u - x', [180 300 200 320], 'Inputs', '+-', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Gain', 'D: 1//Tf', [230 290 270 330], 'Gain', '1/pc.Tf');
    b('simulink/Continuous/Integrator', 'D: x', [300 340 340 380], 'InitialCondition', 'pc.dw0');
    b('simulink/Math Operations/Gain', 'TD', [310 290 350 330], 'Gain', 'pc.TD');

    b('simulink/Math Operations/Sum', 'Suma PID', [620 40 640 140], 'Inputs', '++++', 'IconShape', 'rectangular');
    b('simulink/Lookup Tables/1-D Lookup Table', 'lin (potencia -> apertura)', [680 70 750 110], ...
        'Table', 'pc.lin_g', 'BreakpointsForDimension1', 'pc.lin_P', ...
        'ExtrapMethod', 'Clip');

    conectar(sub, {
        'wref/1', 'Error w/1'
        'w/1', 'Error w/2'
        'Error w/1', 'Banda muerta db1/1'
        'Banda muerta db1/1', '1//RP/1'
        '1//RP/1', 'Error e/1'
        'Pelec/1', 'Filtro Pelec 1//(1+sTt)/1'
        'Filtro Pelec 1//(1+sTt)/1', 'Pref - Pf/1'
        'Pref/1', 'Pref - Pf/2'
        'Pref/1', 'KF/1'
        'Pref - Pf/1', 'bP/1'
        'bP/1', 'Error e/2'
        'Error e/1', 'Kp/1'
        'Kp/1', 'Suma PID/1'
        'Error e/1', '1//Ti/1'
        '1//Ti/1', 'Integral (antiwindup)/1'
        'Integral (antiwindup)/1', 'Suma PID/2'
        'KF/1', 'Suma PID/3'
        'Error w/1', 'D: u - x/1'
        'D: u - x/1', 'D: 1//Tf/1'
        'D: 1//Tf/1', 'D: x/1'
        'D: x/1', 'D: u - x/2'
        'D: 1//Tf/1', 'TD/1'
        'TD/1', 'Suma PID/4'
        'Suma PID/1', 'lin (potencia -> apertura)/1'
        'lin (potencia -> apertura)/1', 'gref/1'});
end


%% ===========================================================================
function construir_servomotor(sub)
% Entrada: gref (pu).  Salida: g (pu), carrera del distribuidor.
    preparar(sub, {'gref'}, {'g'});
    b = @(tipo, nom, pos, varargin) add_block(tipo, [sub '/' nom], 'Position', pos, varargin{:});

    b('simulink/Math Operations/Sum', 'Error posicion', [90 40 110 60], 'Inputs', '+-', 'IconShape', 'rectangular');
    % Kpos actua sobre la servovalvula (+-1 = abierta del todo); con la valvula
    % abierta el servomotor recorre la carrera en VEL s -> velocidad = Kpos*e/VEL
    % (equivale a 1/Tg del DCO con Tg = VEL/Kpos)
    b('simulink/Math Operations/Gain', 'Kpos//VEL (1//Tg)', [140 30 190 70], 'Gain', '1/pc.Tg');
    tp = [sub '/Servovalvula 1//(1+sTp)'];
    add_block('simulink/Ports & Subsystems/Subsystem', tp, 'Position', [220 30 300 70]);
    construir_primer_orden(tp, 'pc.Tp', '0');
    b('simulink/Continuous/Transport Delay', 'Tiempo muerto Tm', [330 30 380 70], ...
        'DelayTime', 'pc.Tm', 'InitialOutput', '0');
    b('simulink/Discontinuities/Saturation', 'VELop // VELcl', [410 30 460 70], ...
        'UpperLimit', '1/pc.VELop', 'LowerLimit', '-1/pc.VELcl');
    b('simulink/Continuous/Integrator', 'Servomotor 1//s', [490 30 530 70], ...
        'InitialCondition', 'pc.g0', 'LimitOutput', 'on', ...
        'UpperSaturationLimit', 'pc.gmax', 'LowerSaturationLimit', 'pc.gmin');
    b('simulink/Discontinuities/Backlash', 'Juego db2', [560 30 610 70], ...
        'BacklashWidth', 'pc.db2', 'InitialOutput', 'pc.g0');

    conectar(sub, {
        'gref/1', 'Error posicion/1'
        'Error posicion/1', 'Kpos//VEL (1//Tg)/1'
        'Kpos//VEL (1//Tg)/1', 'Servovalvula 1//(1+sTp)/1'
        'Servovalvula 1//(1+sTp)/1', 'Tiempo muerto Tm/1'
        'Tiempo muerto Tm/1', 'VELop // VELcl/1'
        'VELop // VELcl/1', 'Servomotor 1//s/1'
        'Servomotor 1//s/1', 'Juego db2/1'
        'Juego db2/1', 'g/1'
        'Juego db2/1', 'Error posicion/2'});
end


%% ===========================================================================
function construir_turbina(sub)
% Entradas: 1 = g (carrera, pu), 2 = w (pu).  Salidas: Pm, q, h (pu).
    preparar(sub, {'g', 'w'}, {'Pm', 'q', 'h'});
    b = @(tipo, nom, pos, varargin) add_block(tipo, [sub '/' nom], 'Position', pos, varargin{:});

    b('simulink/Lookup Tables/1-D Lookup Table', 'Apertura efectiva G', [80 30 150 70], ...
        'Table', 'pc.tab_Geff', 'BreakpointsForDimension1', 'pc.tab_gate', 'ExtrapMethod', 'Clip');
    b('simulink/Discontinuities/Saturation', 'G > 0', [180 30 220 70], ...
        'UpperLimit', '1.2', 'LowerLimit', '1e-3');
    b('simulink/Math Operations/Divide', 'q // G', [260 40 290 90]);
    b('simulink/Math Operations/Math Function', 'h = (q//G)^2', [320 45 360 85], 'Operator', 'square');

    % Columna de agua rigida: Tw*dq/dt = h0 - h - fp*q^2 (h0 = 1 pu)
    b('simulink/Sources/Constant', 'h0 = 1', [320 130 360 150], 'Value', '1');
    b('simulink/Math Operations/Sum', 'h0 - h - hf', [400 110 420 170], 'Inputs', '+--', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Gain', '1//Tw', [450 120 490 160], 'Gain', '1/pc.Tw');
    b('simulink/Continuous/Integrator', 'Caudal q', [520 120 560 160], 'InitialCondition', 'pc.q0');
    b('simulink/Math Operations/Math Function', 'q^2', [520 200 560 230], 'Operator', 'square');
    b('simulink/Math Operations/Gain', 'fp', [450 200 490 230], 'Gain', 'pc.fp');

    % Potencia: Pm = At*h*(q - qNL) - Dt*G*(w - 1)
    b('simulink/Sources/Constant', 'qNL', [580 200 620 220], 'Value', 'pc.qNL');
    b('simulink/Math Operations/Sum', 'q - qNL', [650 150 670 190], 'Inputs', '+-', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Product', 'h*(q - qNL)', [700 60 730 110]);
    b('simulink/Math Operations/Gain', 'At', [760 65 800 105], 'Gain', 'pc.At');
    b('simulink/Sources/Constant', 'wn = 1', [80 270 120 290], 'Value', '1');
    b('simulink/Math Operations/Sum', 'dn = w - 1', [160 250 180 290], 'Inputs', '+-', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Product', 'G*dn', [260 260 290 310]);
    b('simulink/Math Operations/Gain', 'Dt', [320 265 360 305], 'Gain', 'pc.Dt');
    b('simulink/Math Operations/Sum', 'Suma Pm', [840 70 860 130], 'Inputs', '+-', 'IconShape', 'rectangular');

    conectar(sub, {
        'g/1', 'Apertura efectiva G/1'
        'Apertura efectiva G/1', 'G > 0/1'
        'Caudal q/1', 'q // G/1'
        'G > 0/1', 'q // G/2'
        'q // G/1', 'h = (q//G)^2/1'
        'h0 = 1/1', 'h0 - h - hf/1'
        'h = (q//G)^2/1', 'h0 - h - hf/2'
        'fp/1', 'h0 - h - hf/3'
        'h0 - h - hf/1', '1//Tw/1'
        '1//Tw/1', 'Caudal q/1'
        'Caudal q/1', 'q^2/1'
        'q^2/1', 'fp/1'
        'Caudal q/1', 'q - qNL/1'
        'qNL/1', 'q - qNL/2'
        'h = (q//G)^2/1', 'h*(q - qNL)/1'
        'q - qNL/1', 'h*(q - qNL)/2'
        'h*(q - qNL)/1', 'At/1'
        'At/1', 'Suma Pm/1'
        'w/1', 'dn = w - 1/1'
        'wn = 1/1', 'dn = w - 1/2'
        'G > 0/1', 'G*dn/1'
        'dn = w - 1/1', 'G*dn/2'
        'G*dn/1', 'Dt/1'
        'Dt/1', 'Suma Pm/2'
        'Suma Pm/1', 'Pm/1'
        'Caudal q/1', 'q/1'
        'h = (q//G)^2/1', 'h/1'});
end


%% ===========================================================================
function construir_banda_muerta(sub)
% y = (|x| > db1) * (x - dbResta*sign(x)*db1)
%   dbResta = 0: fuera de la banda pasa el error completo (regulador Andritz)
%   dbResta = 1: se resta la banda (equivale al bloque Dead Zone)
    delete_line(sub, 'In1/1', 'Out1/1');
    set_param([sub '/In1'],  'Position', [20 63 50 77]);
    set_param([sub '/Out1'], 'Position', [480 63 510 77]);
    b = @(tipo, nom, pos, varargin) add_block(tipo, [sub '/' nom], 'Position', pos, varargin{:});
    b('simulink/Math Operations/Abs', 'Abs', [90 110 120 140]);
    b('simulink/Logic and Bit Operations/Compare To Constant', '|x| > db1', [150 105 210 145], ...
        'relop', '>', 'const', 'pc.db1');
    b('simulink/Signal Attributes/Data Type Conversion', 'a double', [230 110 270 140], ...
        'OutDataTypeStr', 'double');
    b('simulink/Math Operations/Sign', 'Sign', [90 170 120 200]);
    b('simulink/Math Operations/Gain', 'dbResta*db1', [150 165 210 205], 'Gain', 'pc.dbResta*pc.db1');
    b('simulink/Math Operations/Sum', 'x - resta', [260 55 280 85], 'Inputs', '+-', 'IconShape', 'rectangular');
    b('simulink/Math Operations/Product', 'Producto', [340 60 370 100]);
    add_line(sub, 'In1/1', 'Abs/1', 'autorouting', 'on');
    add_line(sub, 'In1/1', 'Sign/1', 'autorouting', 'on');
    add_line(sub, 'In1/1', 'x - resta/1', 'autorouting', 'on');
    add_line(sub, 'Abs/1', '|x| > db1/1', 'autorouting', 'on');
    add_line(sub, 'Sign/1', 'dbResta*db1/1', 'autorouting', 'on');
    add_line(sub, 'dbResta*db1/1', 'x - resta/2', 'autorouting', 'on');
    add_line(sub, 'x - resta/1', 'Producto/1', 'autorouting', 'on');
    add_line(sub, '|x| > db1/1', 'a double/1', 'autorouting', 'on');
    add_line(sub, 'a double/1', 'Producto/2', 'autorouting', 'on');
    add_line(sub, 'Producto/1', 'Out1/1', 'autorouting', 'on');
end


function construir_primer_orden(sub, T, IC)
% 1/(1+sT) con condicion inicial: dx/dt = (u - x)/T, x(0) = IC.
    delete_line(sub, 'In1/1', 'Out1/1');
    set_param([sub '/In1'],  'Position', [20 43 50 57]);
    set_param([sub '/Out1'], 'Position', [330 43 360 57]);
    add_block('simulink/Math Operations/Sum', [sub '/Error'], ...
        'Inputs', '+-', 'IconShape', 'rectangular', 'Position', [90 38 114 62]);
    add_block('simulink/Math Operations/Gain', [sub '/1//T'], 'Gain', ['1/' T], 'Position', [150 30 200 70]);
    add_block('simulink/Continuous/Integrator', [sub '/x'], 'InitialCondition', IC, 'Position', [240 30 280 70]);
    add_line(sub, 'In1/1', 'Error/1');
    add_line(sub, 'Error/1', '1//T/1');
    add_line(sub, '1//T/1', 'x/1');
    add_line(sub, 'x/1', 'Out1/1');
    add_line(sub, 'x/1', 'Error/2', 'autorouting', 'on');
end


function preparar(sub, entradas, salidas)
% Vacia el subsistema nuevo y crea los puertos con nombre.
    delete_line(sub, 'In1/1', 'Out1/1');
    delete_block([sub '/In1']);
    delete_block([sub '/Out1']);
    for k = 1:numel(entradas)
        add_block('simulink/Sources/In1', [sub '/' entradas{k}], ...
            'Port', num2str(k), 'Position', [-60 30+120*(k-1) -30 44+120*(k-1)]);
    end
    for k = 1:numel(salidas)
        add_block('simulink/Sinks/Out1', [sub '/' salidas{k}], ...
            'Port', num2str(k), 'Position', [900 80+60*(k-1) 930 94+60*(k-1)]);
    end
end


function conectar(sys, lineas)
    for k = 1:size(lineas, 1)
        add_line(sys, lineas{k, 1}, lineas{k, 2}, 'autorouting', 'on');
    end
end
