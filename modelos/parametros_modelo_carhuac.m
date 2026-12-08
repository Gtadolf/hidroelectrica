function pc = parametros_modelo_carhuac(P0_MW, f, varargin)
%PARAMETROS_MODELO_CARHUAC Parametros y condiciones iniciales del modelo no
%   lineal (tuberia NO elastica) de una unidad de C.H. Carhuac, para
%   modelos/Modelo_Carhuac_NoLineal.slx.
%
%   pc = parametros_modelo_carhuac(P0_MW, f)                     % perfil 'andritz2018'
%   pc = parametros_modelo_carhuac(P0_MW, f, 'perfil', 'pes')    % PI de potencia (DCO Fig. 4 + PES)
%   pc = parametros_modelo_carhuac(P0_MW, f, 'Tw', 2.5, ...)     % cualquier campo, nombre/valor
%
%   Entradas:
%     P0_MW  potencia electrica al inicio de la simulacion [MW]
%     f      frecuencia medida [Hz] (vector a 1 muestra/s; se usa f(1))
%
%   Salida: struct 'pc' que el .slx lee completo. Se pasa con
%           in = in.setVariable('pc', pc).
%
%   PERFILES
%   'andritz2018' (por defecto): modelo IEEE HYGOV con los parametros que
%       Andritz envio el 31/10/2018 ("Parametros Regulador G1.pdf"):
%         Temporary Droop r = 0.27        Permanent Droop R = 0.04
%         Governor Time Constant Tr = 0.5 Filter time constant Tf = 0
%         Servo time constant Tg = 8 s    Gate Velocity Limit = 60 s
%         Water starting time Tw = 2.69   Turbine Gain At = 1.5
%         Turbine rated power = 10 MW     Frictional losses factor Dturb = 0.3
%         No load flow qNL = 0.37         Gate limits 0 .. 1.05
%       "Frictional losses factor" es el nombre de Dturb en el HYGOV de
%       PowerFactory (coincide con Dt = 0.306 del DCO). qNL va en pu: el
%       correo dice "m3/s", pero con At = 1/(gFL - gNL) = 1.5 y gmax = 1.05
%       el caudal en vacio es ~0.35-0.37 pu; 0.37 m3/s serian 0.037 pu.
%   'pes': regulador PI de potencia de la Fig. 4 del DCO con los ajustes
%       finales de la puesta en servicio (Kp 0.15, Ti 9 s, estatismo 5 %),
%       y turbina ajustada a la tabla apertura-potencia-caudal medida.
%
%   FUENTES
%   [MAIL] Correo Andritz 31/10/2018, "Parametros Regulador G1.pdf"
%   [DCO]  825775-DCO-10-0001 Rev B "Modelo del regulador de velocidad" (2017)
%   [PES]  825775-DCO-80-0005 Rev B "Informe de puesta en servicio U1/U2" (2018)
%   [LIB]  Munoz-Hernandez, Mansoor, Jones, "Modelling and Controlling
%          Hydropower Plants", Springer 2013, cap. 4

    % ---- perfil (se lee antes, porque cambia los valores por defecto) ----
    perfil = 'andritz2018';
    k = find(strcmpi(varargin(1:2:end), 'perfil'), 1);
    if ~isempty(k), perfil = lower(varargin{2*k}); varargin(2*k-1:2*k) = []; end
    esMail = strcmp(perfil, 'andritz2018');
    if ~esMail && ~strcmp(perfil, 'pes')
        error('perfil debe ser ''andritz2018'' o ''pes''.');
    end
    sel = @(vMail, vPes) iif(esMail, vMail, vPes);

    p = inputParser;
    % ---------------- Generales ----------------
    addParameter(p, 'unidad', 1);                  % 1 o 2 (tabla de la puesta en servicio)
    addParameter(p, 'fn',     60);                 % [Hz]
    addParameter(p, 'Pbase',  10);                 % [MW] "Turbine rated power" [MAIL]; [PES 10.2.19]: 10 MW
    addParameter(p, 'H0',     155.46);             % [m] salto nominal [DCO Tabla 2]
    addParameter(p, 'tipoReg', sel(1, 2));         % 1 = HYGOV [MAIL], 2 = PI de potencia [DCO Fig. 4]

    % ---------------- Turbina y tuberia no elastica [DCO Fig. 1 = LIB Fig. 4.9] ----------------
    addParameter(p, 'Tw',  sel(2.69, 2.7));        % [s] [MAIL] (el PES no lo da; estimado 2.7 s del rechazo al 100 %)
    addParameter(p, 'L',   []);                    % [m]  si se dan L y A: Tw = L*Qbase/(g*A*H0)
    addParameter(p, 'A',   []);                    % [m2]
    addParameter(p, 'fp',  0);                     % perdidas hf = fp*q^2 [LIB 4.7]; [MAIL] no tiene
    addParameter(p, 'Dt',  sel(0.3, 0.306085));    % Dturb: [MAIL] 0.3 / [DCO Tabla 2] 0.306085
    addParameter(p, 'At',  sel(1.5, []));          % [MAIL] 1.5 / [] = ajuste con la tabla del PES
    addParameter(p, 'qNL', sel(0.37, []));         % pu  [MAIL] 0.37 / [] = ajuste con la tabla del PES
    addParameter(p, 'usarTabla', ~esMail);         % true: carrera -> apertura efectiva segun [PES 10.2.17]
                                                   % false: apertura HYGOV directa (q = g*sqrt(h))

    % ---------------- Servomotor [DCO Fig. 3] ----------------
    addParameter(p, 'Tg',    sel(8, 65/8));        % [s] [MAIL] 8 s. [PES 10.1.5] Kp = 8 con carrera 65 s -> 65/8 = 8.1 s
    addParameter(p, 'Tp',    0.35);                % [s] retardo de la servovalvula [DCO Tabla 4] (no esta en HYGOV)
    addParameter(p, 'Tm',    0.565);               % [s] tiempo muerto medido [PES 10.1.2] (no esta en HYGOV)
    addParameter(p, 'VELop', sel(60, 65));         % [s] carrera de apertura: [MAIL] 60 s / [PES 10.1.1] 65 s
    addParameter(p, 'VELcl', sel(60, 65));         % [s] carrera de cierre:   [MAIL] 60 s / [PES 10.1.4] 65 s
    addParameter(p, 'gmax',  sel(1.05, 1));        % [MAIL] 1.05
    addParameter(p, 'gmin',  0);                   % [MAIL] 0
    addParameter(p, 'db2',   0);                   % juego del servomotor [DCO Tabla 4]

    % ---------------- Banda muerta de frecuencia (ambos reguladores) ----------------
    addParameter(p, 'db1',     0.0005);            % pu (0.05 % = 0.03 Hz) [PES 7.10 FRQDB_C]; HYGOV no la trae
    addParameter(p, 'dbResta', 0);                 % 0 = fuera de la banda pasa el error completo
                                                   %     ([PES 10.2.19]: 60.2 Hz -> 0.68 MW medido = 0.67 sin banda)

    % ---------------- Regulador HYGOV [MAIL] (tipoReg = 1) ----------------
    addParameter(p, 'Rperm', 0.04);                % estatismo permanente (sobre la apertura)
    addParameter(p, 'rtemp', 0.27);                % estatismo transitorio
    addParameter(p, 'Tr',  0.5);                   % [s] constante del regulador
    addParameter(p, 'TfH', 0);                     % [s] filtro (0 -> 20 ms en el .slx)

    % ---------------- Regulador PI de potencia [DCO Fig. 4 + PES] (tipoReg = 2) ----------------
    addParameter(p, 'RP',  0.05);                  % estatismo 5 % [PES 7.10]
    addParameter(p, 'bP',  1);                     % 1 = control de potencia
    addParameter(p, 'Kp',  0.15);                  % [PES 7.10 KP_POC_C]
    addParameter(p, 'Ti',  9);                     % [s] [PES 7.10 TI_POC_C]
    addParameter(p, 'PIserie', 0);                 % 0 = paralelo: u = Kp*e + integral(e)/Ti
    addParameter(p, 'TD',  0);                     % [s] [PES 7.10]
    addParameter(p, 'Tf',  0.2);                   % [s] filtro de la derivada [DCO Tabla 7]
    addParameter(p, 'KF',  0);                     % [PES 7.10 KFF_POC_C]
    addParameter(p, 'Tt',  2);                     % [s] filtro de la medida de potencia [DCO Tabla 7]
    addParameter(p, 'umin', 0);
    addParameter(p, 'umax', 1.15);

    addParameter(p, 'Pref_MW', []);                % [] = la que deja a la unidad en regimen en t = 0
    parse(p, varargin{:});
    o = p.Results;

    pc = rmfield(o, {'L', 'A', 'At', 'qNL', 'Pref_MW', 'usarTabla'});
    pc.perfil = perfil;

    %% 1) Turbina: apertura efectiva, At, qNL
    if o.unidad == 1                               % [PES 10.2.17]: apertura %, P MW, Q m3/s
        tab = [20 0.92 1.30; 30 1.93 2.03; 40 3.18 2.75; 50 4.41 3.55; 60 5.65 4.38;
               70 7.03 5.32; 80 8.18 6.05; 90 9.51 6.77; 93.5 10.00 7.10];
    else
        tab = [20 1.39 1.37; 30 2.07 2.01; 40 3.23 2.72; 50 4.50 3.55; 60 5.75 4.39;
               70 7.01 5.23; 80 8.26 6.04; 90 9.43 6.77; 94.34 10.00 7.12];
    end
    if o.usarTabla
        gate = tab(:, 1) / 100;  Pmw = tab(:, 2);  Q = tab(:, 3);
        pend  = (Q(end) - Q(end-1)) / (gate(end) - gate(end-1));
        Qbase = Q(end) + pend * (1 - gate(end));             % caudal con G = 1
        for it = 1:5
            q = Q / Qbase;  h = 1 - o.fp * q.^2;  Geff = q ./ sqrt(h);
            G1 = Geff(end) + (Geff(end) - Geff(end-1)) / (gate(end) - gate(end-1)) * (1 - gate(end));
            Qbase = Qbase * G1;
        end
        q = Q / Qbase;  h = 1 - o.fp * q.^2;  Geff = q ./ sqrt(h);
        pc.tab_gate = [0; gate; 1.2];
        pc.tab_Geff = [0; Geff; 1.2];
        Ppu = Pmw / o.Pbase;
        if isempty(o.At) || isempty(o.qNL)
            x = [h .* q, -h] \ Ppu;                           % P = At*h*q - (At*qNL)*h  [LIB 4.2]
            pc.At = x(1);  pc.qNL = x(2) / x(1);
        else
            pc.At = o.At;  pc.qNL = o.qNL;
        end
        pc.errorAjusteTabla_MW = max(abs(pc.At * h .* (q - pc.qNL) - Ppu)) * o.Pbase;
    else
        pc.tab_gate = [0; 1.2];                               % HYGOV: G = g
        pc.tab_Geff = [0; 1.2];
        pc.At = o.At;  pc.qNL = o.qNL;
        % caudal base para que P = 1 pu con el caudal medido a 10 MW [PES 10.2.17]
        Qbase = tab(end, 3) / (1/pc.At + pc.qNL);
        pc.errorAjusteTabla_MW = NaN;
    end
    pc.Qbase = Qbase;
    if ~isempty(o.L) && ~isempty(o.A)
        pc.Tw = o.L * Qbase / (9.81 * o.A * o.H0);
    end

    %% 2) Linealizacion 'lin' del PI de potencia: potencia -> apertura [DCO 2.1]
    pc.lin_P = linspace(0, 1.15, 47)';
    pc.lin_g = arrayfun(@(P) apertura_para_potencia(pc, P, 0), pc.lin_P);

    %% 3) Condiciones iniciales: unidad en regimen con P0 y f(1)
    pc.P0 = P0_MW / o.Pbase;
    pc.w0 = f(1) / o.fn;                                      % unidad sincronizada: w = f/fn
    [pc.g0, pc.q0, pc.Geff0] = apertura_para_potencia(pc, pc.P0, pc.w0 - 1);
    zona = @(x) (abs(x) > o.db1) * (x - o.dbResta * sign(x) * o.db1);

    % HYGOV: e = Pref_g - DZ(w-1) - R*c = 0 con c = g0
    pc.c0    = pc.g0;
    pc.Prefg = zona(pc.w0 - 1) + o.Rperm * pc.c0;

    % PI de potencia: e = DZ(1-w)/RP + bP*(Pref - Pf) = 0
    pc.u0 = interp1(pc.lin_g, pc.lin_P, pc.g0, 'linear', 'extrap');
    if isempty(o.Pref_MW)
        pc.Pref = pc.P0 - zona(1 - pc.w0) / (o.RP * o.bP);
    else
        pc.Pref = o.Pref_MW / o.Pbase;
    end
    pc.xI0 = pc.u0 - o.KF * pc.Pref;
    pc.dw0 = 1 - pc.w0;

    % Estatismo equivalente en potencia (para informar): dP/dw en regimen
    if o.tipoReg == 1
        pc.estatismoEquivalente = o.Rperm / (pc.At * pendiente_PG(pc));   % R esta definido sobre la apertura
    else
        pc.estatismoEquivalente = o.RP;
    end
end


function [g, q, G] = apertura_para_potencia(pc, P, dn)
% Regimen permanente [LIB 4.2, 4.11]: P = At*h*(q - qNL) - Dt*G*dn,
% h = 1 - fp*q^2, G = q/sqrt(h); devuelve la carrera g que da esa G.
    fpot = @(q) pc.At * (1 - pc.fp*q.^2) .* (q - pc.qNL) ...
                - pc.Dt * (q ./ sqrt(1 - pc.fp*q.^2)) * dn - P;
    q = fzero(fpot, [pc.qNL * 0.5, 1.4]);
    G = q / sqrt(1 - pc.fp * q^2);
    g = interp1(pc.tab_Geff, pc.tab_gate, G, 'linear', 'extrap');
end

function k = pendiente_PG(pc)
% dG/dg (1 si no hay tabla): para convertir el estatismo de apertura a potencia
    k = 1;
    if numel(pc.tab_gate) > 2
        k = mean(diff(pc.tab_Geff(2:end-1)) ./ diff(pc.tab_gate(2:end-1)));
    end
end

function v = iif(c, a, b)
    if c, v = a; else, v = b; end
end
