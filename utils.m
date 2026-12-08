function u = utils()
%UTILS Funciones auxiliares de la evaluacion PR-21 con el MODELO ESTANDAR
%   DEL COES (Anexo 3, numeral 2.2, Figura A3.2), todas en un solo archivo.
%
%   Dos secciones:
%
%     1) FUNCIONES GENERALES — no dependen del modelo: leen el Libro_RPF,
%        aplican los filtros normativos, arman y exportan el reporte.
%
%     2) MODELO ESTANDAR COES — todo lo que toca el .slx: abrirlo,
%        simularlo, estimar sus parametros y aplicar la prueba de escalon.
%        Es la "caja negra": si mas adelante se evalua un Modelo Propio,
%        se reemplaza SOLO esta seccion y main.m no cambia.
%
%   Uso desde main.m:
%       u = utils();
%       datos = u.cargar_libro_rpf(archivo);
%       res   = u.evaluar_unidad(P, f, cfg, i, urs);
%
%   Por que un struct de function handles: MATLAB solo permite UNA funcion
%   publica por archivo; las demas quedan locales. Guardar un handle (@)
%   a cada funcion local en un struct permite llamarlas desde main.m.

    % --- 1) Generales ---
    u.cargar_libro_rpf      = @cargar_libro_rpf;
    u.validar_configuracion = @validar_configuracion;
    u.validar_unidades      = @validar_unidades;
    u.info_urs              = @info_urs;
    u.guardar_salida_mat    = @guardar_salida_mat;
    u.fila_resultado        = @fila_resultado;
    u.exportar_resultados   = @exportar_resultados;

    % --- 2) Modelo (cfg.tipoModelo: 'estandar' | 'carhuac') ---
    u.abrir_modelo          = @abrir_modelo;
    u.evaluar_unidad        = @evaluar_unidad;
    u.modelo_activo         = @modelo_activo;
end


%% ==========================================================================
%  1) FUNCIONES GENERALES
%% ==========================================================================

function datos = cargar_libro_rpf(rutaCsv)
%CARGAR_LIBRO_RPF Lee un CSV formato "Libro_RPF" del Centro de Despacho.
%
%   Formato (3 filas de cabecera + datos, 1 fila = 1 segundo):
%     fila1: Codigos,      cod1, cod1, cod2, cod2, ...
%     fila2: Filtro/Hora,  tipo1, seg1, tipo2, seg2, ...
%     fila3: (vacio/Consistencia)
%     fila4+: idx, Pot1, Frec1, Pot2, Frec2, ..., [auxiliares...]
%
%   Solo las primeras 2*nEquipos columnas son P/F. Lo que venga despues
%   queda sin interpretar en datos.auxiliares (en URS: pares
%   [Consigna_MW, StatusAGC] por unidad — ver info_urs).

    fid = fopen(rutaCsv, 'r');
    if fid == -1
        error('No se pudo abrir %s', rutaCsv);
    end
    cierre = onCleanup(@() fclose(fid));   % se cierra aunque fgetl falle
    filaCodigos  = strsplit(strtrim(fgetl(fid)), ',');
    filaTipoHora = strsplit(strtrim(fgetl(fid)), ',');
    clear cierre

    codigosNum    = cellfun(@(s) round(str2double(s)), filaCodigos(2:end));
    codigosNum    = codigosNum(~isnan(codigosNum));        % ignora cabeceras vacias
    codigosUnicos = unique(codigosNum, 'stable');
    nEquipos      = numel(codigosUnicos);

    tipoHora = cellfun(@str2double, filaTipoHora(2:end));

    raw = readmatrix(rutaCsv, 'NumHeaderLines', 3);
    if size(raw, 2) < 1 + 2*nEquipos
        error('%s: se esperaban %d columnas de P/F y hay %d.', ...
            rutaCsv, 2*nEquipos, size(raw, 2) - 1);
    end
    auxiliares = raw(:, 2 + 2*nEquipos:end);
    raw        = raw(:, 2:1 + 2*nEquipos);   % col.1 = indice de segundo, se descarta

    datos = struct();
    datos.codigos       = codigosUnicos;
    datos.tipoOriginal  = tipoHora(1:2:2*nEquipos);
    datos.segundoInicio = tipoHora(2:2:2*nEquipos);
    datos.P             = raw(:, 1:2:end);     % columnas impares = potencia
    datos.F             = raw(:, 2:2:end);     % columnas pares   = frecuencia
    datos.auxiliares    = auxiliares;
    datos.nMuestras     = size(raw, 1);
    datos.archivo       = rutaCsv;
end


%% ------------------------------------------------------------------------
function validar_configuracion(datos, cfg)
%VALIDAR_CONFIGURACION Falla con un mensaje claro si config_modelo.m no
%   tiene un PEf/PMT por cada unidad del archivo.
    n = numel(datos.codigos);
    if numel(cfg.PEf) ~= n || numel(cfg.PMT) ~= n
        error(['El archivo trae %d unidades (%s) pero config_modelo.m define ' ...
               '%d PEf y %d PMT. Deben coincidir en cantidad y orden.'], ...
               n, mat2str(datos.codigos), numel(cfg.PEf), numel(cfg.PMT));
    end
end


%% ------------------------------------------------------------------------
function estado = validar_unidades(datos, cfg)
%VALIDAR_UNIDADES Chequeo previo a simular (Anexo 3, 1.3): por unidad y
%   filtro, potencia estable (±5%) y porcentajes de frecuencia c3/c4/c5.
%
%   estado.operativo      — false si TODAS las unidades tienen P = 0
%   estado.estadosUnidad  — 1 x nEquipos, true si la unidad opero
%   estado.porEquipo(i,f) — cumple, c3, c4, c5, potenciaEstable
%
%   Informativo: el filtro que manda es el que ya asigno el CDA (B2).
%   main.m lo imprime para poder contrastarlo.

    nEquipos = numel(datos.codigos);

    estado = struct();
    estado.operativo     = any(datos.P(:) ~= 0);
    estado.estadosUnidad = any(datos.P ~= 0, 1);

    plantilla = struct('cumple', false, 'c3', NaN, 'c4', NaN, 'c5', NaN, ...
                       'potenciaEstable', false, 'muestrasInsuficientes', true);
    estado.porEquipo = repmat(plantilla, nEquipos, numel(cfg.filtros));

    if ~estado.operativo
        return
    end

    [Min1, Min2, Max1, Max2] = limites_frecuencia(cfg);

    for i = 1:nEquipos
        for k = 1:numel(cfg.filtros)
            ventana = cfg.filtros(k).ventana;
            if datos.nMuestras < ventana
                continue
            end
            P = datos.P(1:ventana, i);
            F = datos.F(1:ventana, i);

            refP            = P(1);
            potenciaEstable = refP ~= 0 && all(abs(P - refP) <= 0.05 * refP);

            c3 = sum(F >= Min2 & F < Min1) / ventana;   % bajo la banda muerta
            c4 = sum(F > Max1  & F <= Max2) / ventana;  % sobre la banda muerta
            c5 = sum(F < Min2  | F > Max2)  / ventana;  % fuera de [fmin_gen, fmax_gen]

            cumple = potenciaEstable && c3 > cfg.filtros(k).umbral ...
                     && c4 > cfg.filtros(k).umbral && c5 < 0.02;

            estado.porEquipo(i, k) = struct('cumple', cumple, 'c3', c3, 'c4', c4, ...
                'c5', c5, 'potenciaEstable', potenciaEstable, 'muestrasInsuficientes', false);
        end
    end
end


%% ------------------------------------------------------------------------
function urs = info_urs(datos, i, n, cfg)
%INFO_URS Datos de AGC de la unidad i en las primeras n muestras.
%
%   urs.esURS        — el archivo trae columnas [Consigna, StatusAGC]
%   urs.regulando    — AGC = 1 durante TODA la ventana
%   urs.setPointProm — consigna promedio [MW] (NaN si no es URS)
%   urs.condAGC      — 1/0 para el reporte; -1000 si no aplica

    nEquipos = numel(datos.codigos);
    tieneCols = size(datos.auxiliares, 2) >= 2 * nEquipos;

    if ischar(cfg.esURS) || isstring(cfg.esURS)
        esURS = tieneCols;                         % 'auto'
    else
        esURS = logical(cfg.esURS);
        if esURS && ~tieneCols
            error('cfg.esURS = true pero %s no trae columnas [Consigna, AGC].', datos.archivo);
        end
    end

    urs = struct('esURS', esURS, 'regulando', false, 'setPointProm', NaN, 'condAGC', -1000);
    if ~esURS
        return
    end

    consigna = datos.auxiliares(1:n, 2*i - 1);
    agc      = datos.auxiliares(1:n, 2*i);
    urs.regulando    = all(agc == 1);
    urs.setPointProm = mean(consigna);
    urs.condAGC      = double(urs.regulando);
end


%% ------------------------------------------------------------------------
function destino = guardar_salida_mat(tiempo, potencia, archivoOrigen, codigo, rutaSalida)
%GUARDAR_SALIDA_MAT Escribe el .mat de salida en el formato OFICIAL COES:
%   variable 'salida' de dos columnas [tiempo(s), potencia del modelo(MW)].
%   Un archivo por unidad: <Libro_RPF>_<codigo>.mat

    tiempo = tiempo(:);  potencia = potencia(:);
    if numel(tiempo) ~= numel(potencia)
        error('guardar_salida_mat: tiempo (%d) y potencia (%d) no tienen la misma longitud.', ...
            numel(tiempo), numel(potencia));
    end
    if ~exist(rutaSalida, 'dir')
        mkdir(rutaSalida);
    end
    [~, nombreBase] = fileparts(archivoOrigen);
    destino = fullfile(rutaSalida, sprintf('%s_%d.mat', nombreBase, codigo));

    salida = [tiempo, potencia];  %#ok<NASGU>
    save(destino, 'salida', '-v7');
end


%% ------------------------------------------------------------------------
function fila = fila_resultado(datos, cfg, i, estadoTexto, filtro, res, urs)
%FILA_RESULTADO Una fila del reporte resumen para la unidad i.
%
%   estadoTexto: EVALUADO | R2_BAJO | NO_EVALUABLE | NO_OPERATIVO | ERROR_MODELO
%   filtro:      valor de la columna Filtro (1-5 del CDA, 6 = error del modelo)
%   res:         struct de evaluar_unidad, o [] si no se simulo
%   urs:         struct de info_urs, o [] si no aplica
%
%   Convencion: -1000 = "no aplica" (no hubo evaluacion de ese campo).
%   Reglas de negocio de RPNS/INC sin simulacion:
%     NO_EVALUABLE (Filtro 4) -> RPNS = 0, INC = 0   (Anexo 3, 4.f)
%     NO_OPERATIVO (Filtro 5) / ERROR_MODELO -> -1000

    NA = -1000;
    v = struct('Estatismo', NA, 'BM_mHz', NA, 'T', NA, 'Pref', NA, 'P_TAp', NA, ...
               'R2', NA, 'RPNS', NA, 'INC', NA, 'BasePoint', NA, 'CondAGC', NA, ...
               'R', NA, 'Cinicial', NA, 'DeltaP0', NA, 'RA', NA, 'dfmax', NA, 'Ventana', NA);

    if strcmp(estadoTexto, 'NO_EVALUABLE')
        v.RPNS = 0;  v.INC = 0;
    end

    if ~isempty(res)
        v.Estatismo = res.pctE;
        v.BM_mHz    = res.par.BM * 1000;
        v.T         = res.par.T;
        v.Pref      = res.par.Pref;
        v.P_TAp     = res.par.Pref + res.dP0;
        v.R2        = res.R2;
        v.RPNS      = res.RPNS;
        v.INC       = res.INC;
        v.R         = res.par.R;
        v.Cinicial  = res.par.Cinicial;
        v.DeltaP0   = res.dP0;
        v.RA        = res.RA;
        v.dfmax     = res.dfmax;
        v.Ventana   = numel(res.P);
    end

    % URS: el valor de referencia se reporta en BasePoint, no en Pref
    % (decision de FORMATO, fuera de la caja negra a proposito).
    if ~isempty(urs) && urs.esURS
        v.CondAGC = urs.condAGC;
        if ~isempty(res)
            v.BasePoint = v.Pref;
            v.Pref      = NA;
        end
    end

    fila = table(datos.codigos(i), v.Estatismo, v.BM_mHz, v.T, v.Pref, v.P_TAp, ...
        cfg.PEf(i), cfg.PMT(i), v.R2, v.RPNS, v.INC, filtro, datos.segundoInicio(1), ...
        0, v.BasePoint, v.CondAGC, string(datos.archivo), ...
        string(estadoTexto), v.R, v.Cinicial, v.DeltaP0, v.RA, v.dfmax, v.Ventana, ...
        'VariableNames', nombres_columnas());
end


%% ------------------------------------------------------------------------
function destino = exportar_resultados(resultados, rutaSalida)
%EXPORTAR_RESULTADOS Escribe la tabla consolidada a CSV.
    if ~exist(rutaSalida, 'dir')
        mkdir(rutaSalida);
    end
    destino = fullfile(rutaSalida, 'Resultados_Evaluacion_PR21.csv');
    writetable(resultados, destino);
end


%% ==========================================================================
%  2) MODELO ESTANDAR COES (caja negra)
%
%  Modelo (Fig. A3.2):  T dP/dt + P = Pref + DeadZone(fn - f, BM) / R
%  limitado a [Min(PMT,Pmin), Max(PEf,Pmax)].
%  Ver modelos/crear_modelo_estandar_coes.m para el detalle del .slx.
%% ==========================================================================

function cierre = abrir_modelo(cfg)
%ABRIR_MODELO Carga el .slx (lo construye si no existe) y activa Fast
%   Restart para que las cientos de simulaciones de la estimacion no
%   recompilen el modelo cada vez. Devuelve un onCleanup: cuando esa
%   variable se borra, el modelo sale de Fast Restart y se cierra.

    addpath(cfg.rutaModelos);
    mdl = modelo_activo(cfg);
    if ~exist(fullfile(cfg.rutaModelos, [mdl '.slx']), 'file')
        fprintf('No existe %s.slx: se construye.\n', mdl);
        if es_carhuac(cfg)
            crear_modelo_carhuac();
        else
            crear_modelo_estandar_coes();
        end
    end
    load_system(mdl);
    set_param(mdl, 'FastRestart', 'on');
    cierre = onCleanup(@() cerrar_modelo(mdl));
end

function cerrar_modelo(mdl)
    if bdIsLoaded(mdl)
        set_param(mdl, 'FastRestart', 'off');
        close_system(mdl, 0);
    end
end


%% ------------------------------------------------------------------------
function mdl = modelo_activo(cfg)
%MODELO_ACTIVO Nombre del .slx segun cfg.tipoModelo.
    if es_carhuac(cfg)
        mdl = 'Modelo_Carhuac_NoLineal';
    else
        mdl = cfg.modeloSimulink;
    end
end

function tf = es_carhuac(cfg)
    tf = isfield(cfg, 'tipoModelo') && strcmpi(cfg.tipoModelo, 'carhuac');
end


%% ------------------------------------------------------------------------
function res = evaluar_unidad(P, f, cfg, i, urs)
%EVALUAR_UNIDAD Despacha segun cfg.tipoModelo:
%   'estandar' -> Modelo Estandar COES con estimacion de parametros
%   'carhuac'  -> modelo no lineal de Carhuac con parametros DECLARADOS (sin ajuste)
    if es_carhuac(cfg)
        res = evaluar_unidad_carhuac(P, f, cfg, i, urs);
    else
        res = evaluar_unidad_estandar(P, f, cfg, i, urs);
    end
end


%% ------------------------------------------------------------------------
function res = evaluar_unidad_carhuac(P, f, cfg, i, urs)
%EVALUAR_UNIDAD_CARHUAC Modelo propio no lineal (Modelo_Carhuac_NoLineal.slx)
%   con los parametros declarados (perfil de cfg.carhuac), SIN estimacion:
%   1) la unidad parte en regimen con P0 = promedio de los 5 primeros s
%   2) se simula con la frecuencia medida -> R2 contra la P medida
%   3) escalon fn - dfmax desde regimen a fn, aporte dP0 en t = TAp
%   4) %RPNS e INC (misma formula que el modelo estandar)
%   Los campos de res son los mismos que en el modelo estandar; en res.par:
%   BM = banda muerta del regulador, R = estatismo equivalente, T = NaN
%   (no hay una unica constante de tiempo), Pref = Cinicial = P0.

    P = P(:);  f = f(:);
    if any(isnan(P)) || any(isnan(f))
        error('La ventana tiene valores vacios/NaN en P o f.');
    end
    mdl  = modelo_activo(cfg);
    PEf  = cfg.PEf(i);
    opc  = namedargs2cell(cfg.carhuac);
    P0   = mean(P(1:min(5, end)));

    % 1-2) Simulacion con la frecuencia medida
    t    = (0:numel(P)-1)';
    pc   = parametros_modelo_carhuac(P0, f, opc{:});
    Psim = simular_modelo(mdl, struct('pc', pc, 'f_in', [t f], 'Tfin', t(end)));
    R2   = coef_determinacion(P, Psim);

    % 3) Escalon desde regimen a fn
    dfmax = cfg.Estatismo * cfg.RA * cfg.fn / 10000 + cfg.BM;
    tEsc  = (0:cfg.TAp + 30)';
    pcE   = parametros_modelo_carhuac(P0, cfg.fn, opc{:});
    fEsc  = [0, cfg.fn; 0.01, cfg.fn - dfmax; tEsc(end), cfg.fn - dfmax];
    Pesc  = simular_modelo(mdl, struct('pc', pcE, 'f_in', fEsc, 'Tfin', tEsc(end)));
    dP0modelo = Pesc(cfg.TAp + 1) - Pesc(1);

    % 4) Calificacion
    base = P0;
    if ~isempty(urs) && urs.regulando
        base = urs.setPointProm;            % URS con AGC: RA = %RA x SetPointprom
    end
    RA  = cfg.RA / 100 * base;
    dP0 = dP0modelo;
    if R2 < cfg.umbralR2
        dP0 = 0;
    end
    RPNS = max(1 - dP0 / RA, 0) * 100;
    INC  = max(cfg.mINC * log(RPNS / 100) + 1, 0);

    s = pc.estatismoEquivalente;            % pu sobre pc.Pbase
    res = struct();
    res.par       = struct('BM', pc.db1 * cfg.fn, 'R', s * cfg.fn / pc.Pbase, 'T', NaN, ...
                           'Pref', base, 'Cinicial', P0);
    res.pctE      = s * 100 * PEf / pc.Pbase;   % estatismo equivalente referido a PEf
    res.P         = P;
    res.Psim      = Psim;
    res.tiempo    = t;
    res.R2        = R2;
    res.dfmax     = dfmax;
    res.tEsc      = tEsc;
    res.Pesc      = Pesc;
    res.dP0modelo = dP0modelo;
    res.dP0       = dP0;
    res.RA        = RA;
    res.RPNS      = RPNS;
    res.INC       = INC;
    res.g0        = pc.g0;                  % apertura inicial (pu)
end


%% ------------------------------------------------------------------------
function res = evaluar_unidad_estandar(P, f, cfg, i, urs)
%EVALUAR_UNIDAD_ESTANDAR Metodologia completa para UNA unidad:
%   1) condiciones iniciales (Metodologia 2017, lamina 17)
%   2) estimacion de BM, R, T, Pref, Cinicial  -> R2      (Anexo 3, 2.2 y 4.a)
%   3) escalon fn - dfmax, aporte dP0 en t = TAp          (Anexo 3, 3)
%   4) %RPNS e INC                                         (Anexo 3, 4.d y 4.e)

    P = P(:);  f = f(:);
    if any(isnan(P)) || any(isnan(f))
        error('La ventana tiene valores vacios/NaN en P o f.');
    end
    PEf = cfg.PEf(i);
    PMT = cfg.PMT(i);

    % 1) Condiciones iniciales
    par0 = parametros_estandar_coes(P, f, PEf, PMT, 'BM', cfg.BM, ...
        'Estatismo', cfg.Estatismo, 'T', cfg.estimacion.T0, 'fn', cfg.fn);

    % URS regulando con AGC: Pref es un DATO (SetPoint promedio), no se estima
    fijarPref = ~isempty(urs) && urs.regulando;
    if fijarPref
        par0.Pref = urs.setPointProm;
    end

    % 2) Estimacion
    if cfg.estimacion.activar
        par = estimar_parametros(par0, P, cfg, PEf, fijarPref);
    else
        par = par0;
    end
    Psim = simular_modelo(cfg.modeloSimulink, par);
    R2   = coef_determinacion(P, Psim);

    % 3) Escalon que agota la reserva asignada
    dfmax = cfg.Estatismo * cfg.RA * cfg.fn / 10000 + cfg.BM;   % Anexo 3, 1.1
    tEsc  = (0:cfg.TAp + 30)';
    parEsc          = par;
    parEsc.f_in     = [tEsc, (cfg.fn - dfmax) * ones(size(tEsc))];   % formula (4)
    parEsc.Cinicial = par.Pref;                                       % parte en regimen
    parEsc.Tfin     = tEsc(end);
    Pesc = simular_modelo(cfg.modeloSimulink, parEsc);
    dP0modelo = Pesc(cfg.TAp + 1) - par.Pref;                         % indice 1 = t 0

    % 4) Calificacion
    RA  = cfg.RA / 100 * par.Pref;        % RA = %RA x Pref  (o x SetPointprom si URS)
    dP0 = dP0modelo;
    if R2 < cfg.umbralR2
        dP0 = 0;                          % Anexo 3, 4.a
    end
    RPNS = max(1 - dP0 / RA, 0) * 100;
    INC  = max(cfg.mINC * log(RPNS / 100) + 1, 0);

    res = struct();
    res.par       = par;
    res.pctE      = par.R * 100 * PEf / cfg.fn;   % formula (3)
    res.P         = P;
    res.Psim      = Psim;
    res.tiempo    = (0:numel(P)-1)';
    res.R2        = R2;
    res.dfmax     = dfmax;
    res.tEsc      = tEsc;
    res.Pesc      = Pesc;
    res.dP0modelo = dP0modelo;
    res.dP0       = dP0;
    res.RA        = RA;
    res.RPNS      = RPNS;
    res.INC       = INC;
end


%% ------------------------------------------------------------------------
function par = estimar_parametros(par0, P, cfg, PEf, fijarPref)
%ESTIMAR_PARAMETROS Minimos cuadrados (lsqnonlin) sobre el .slx.
%   x = [BM, R, T, Pref, Cinicial]; si fijarPref, Pref no se mueve.
%   Restricciones de la Metodologia: todos > 0, acotados por cfg.estimacion.

    e  = cfg.estimacion;
    Rr = e.Estatismo * cfg.fn ./ (100 * PEf);   % rango de R a partir del rango de %E

    x0 = [par0.BM,  par0.R, par0.T,  par0.Pref,     par0.Cinicial];
    lb = [e.BM(1),  Rr(1),  e.T(1),  par0.Pmin_lim, par0.Pmin_lim];
    ub = [e.BM(2),  Rr(2),  e.T(2),  par0.Pmax_lim, par0.Pmax_lim];

    libres = true(1, 5);
    if fijarPref
        libres(4) = false;
    end
    x0 = min(max(x0, lb), ub);   % el punto inicial debe estar dentro de los limites

    completar = @(xl) aplicar_x(par0, unir(x0, libres, xl));
    residuo   = @(xl) simular_modelo(cfg.modeloSimulink, completar(xl)) - P;

    opts = optimoptions('lsqnonlin', 'Display', 'off', ...
        'MaxFunctionEvaluations', e.maxEvaluaciones, ...
        'TypicalX', x0(libres), 'FiniteDifferenceStepSize', 1e-3);
    xl  = lsqnonlin(residuo, x0(libres), lb(libres), ub(libres), opts);
    par = completar(xl);
end

function x = unir(x0, libres, xl)
    x = x0;
    x(libres) = xl;
end

function par = aplicar_x(par, x)
    par.BM = x(1);  par.R = x(2);  par.T = x(3);  par.Pref = x(4);  par.Cinicial = x(5);
end


%% ------------------------------------------------------------------------
function Psim = simular_modelo(mdl, par)
%SIMULAR_MODELO Pasa cada campo de 'par' como variable del modelo con
%   Simulink.SimulationInput (sin assignin ni workspaces implicitos) y
%   devuelve P_sim como vector columna (1 muestra/s).
    in = Simulink.SimulationInput(mdl);
    nombres = fieldnames(par);
    for k = 1:numel(nombres)
        in = in.setVariable(nombres{k}, par.(nombres{k}));
    end
    out  = sim(in, 'ShowProgress', 'off');
    Psim = out.get('P_sim');
    Psim = Psim(:);
end


%% ==========================================================================
%  Funciones privadas de soporte
%% ==========================================================================

function R2 = coef_determinacion(medida, simulada)
% R2 entre potencia medida y del modelo. Senal constante -> 0 (no NaN),
% para que la comparacion contra el umbral sea explicita.
    n = min(numel(medida), numel(simulada));
    r = corrcoef(medida(1:n), simulada(1:n));
    R2 = r(1, 2)^2;
    if isnan(R2)
        R2 = 0;
    end
end

function [Min1, Min2, Max1, Max2] = limites_frecuencia(cfg)
% Bandas de frecuencia normativas (Anexo 3, 1.1, 1.2 y 1.3.d)
    dfmax = cfg.Estatismo * cfg.RA * cfg.fn / 10000 + cfg.BM;
    Min1 = cfg.fn - cfg.BM + 0.01;
    Min2 = cfg.fn - 1.2 * dfmax;
    Max1 = cfg.fn + cfg.BM - 0.01;
    Max2 = cfg.fn + 1.2 * dfmax;
end

function nombres = nombres_columnas()
% Las 17 primeras columnas mantienen el esquema anterior de la plantilla;
% las siguientes son nuevas y explicitan los resultados del Modelo Estandar.
    nombres = {'Codigo', 'Estatismo', 'BM_mHz', 'Const_tiempo', 'Pref', 'P_TAp', ...
               'Pmax', 'Pmin', 'correlacion', 'RPNS', 'Incumplimiento', 'Filtro', ...
               'Hora', 'Consistencia', 'BasePoint', 'Cond_AGC', 'Archivo', ...
               'Estado', 'R_HzMW', 'Cinicial', 'DeltaP0_MW', 'RA_MW', 'dfmax_Hz', 'Ventana_s'};
end
