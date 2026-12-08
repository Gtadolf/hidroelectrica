function varargout = puente_python(accion, varargin)
%PUENTE_PYTHON Interfaz entre analizar_tramos.py (orquestador) y el Modelo
%   Estandar COES en Simulink. Python lee datos, arma tramos y grafica;
%   la simulacion (.slx) y la estimacion (lsqnonlin) ocurren aqui, con la
%   MISMA logica que main.m (utils.m -> evaluar_unidad).
%
%   cfgEf = puente_python('abrir', overrides)
%       Carga config_modelo.m, aplica 'overrides' (struct, puede ser vacio;
%       'estimacion' se mezcla campo a campo), abre el .slx con Fast Restart.
%       Devuelve la configuracion efectiva (solo escalares/vectores).
%
%   res = puente_python('evaluar', P, f, PEf, PMT, urs)
%       Evalua UNA unidad en UN tramo. urs = struct(esURS, regulando,
%       setPointProm, condAGC). Devuelve parametros, R2, Psim, escalon,
%       dP0, RA, %RPNS e INC como numeros (sin structs anidados).
%
%   puente_python('cerrar')
%       Sale de Fast Restart y cierra el modelo.

    persistent cfg u cierre  %#ok<PUSE>

    switch lower(accion)
        case 'abrir'
            cfg = config_modelo();
            u   = utils();
            if nargin > 1 && isstruct(varargin{1})
                cfg = mezclar(cfg, varargin{1});
            end
            cierre = u.abrir_modelo(cfg);   % onCleanup: vive mientras exista la variable
            varargout{1} = struct( ...
                'modelo', u.modelo_activo(cfg), 'tipoModelo', cfg.tipoModelo, ...
                'perfil', cfg.carhuac.perfil, 'fn', cfg.fn, 'Estatismo', cfg.Estatismo, ...
                'RA', cfg.RA, 'BM', cfg.BM, 'umbralR2', cfg.umbralR2, 'TAp', cfg.TAp, ...
                'mINC', cfg.mINC, 'PEf', cfg.PEf, 'PMT', cfg.PMT, ...
                'estimacionActiva', cfg.estimacion.activar);

        case 'evaluar'
            if isempty(cfg)
                error('puente_python: llamar primero a puente_python(''abrir'', ...).');
            end
            [P, f, PEf, PMT, urs] = varargin{1:5};
            c = cfg;
            c.PEf = double(PEf);   % la unidad se evalua como "unidad 1" con sus datos
            c.PMT = double(PMT);
            urs.esURS     = logical(urs.esURS);
            urs.regulando = logical(urs.regulando);
            r = u.evaluar_unidad(double(P(:)), double(f(:)), c, 1, urs);

            varargout{1} = struct( ...
                'BM', r.par.BM, 'R', r.par.R, 'T', r.par.T, 'Pref', r.par.Pref, ...
                'Cinicial', r.par.Cinicial, 'pctE', r.pctE, 'R2', r.R2, ...
                'Psim', r.Psim(:)', 'dfmax', r.dfmax, 'tEsc', r.tEsc(:)', 'Pesc', r.Pesc(:)', ...
                'dP0modelo', r.dP0modelo, 'dP0', r.dP0, 'RA', r.RA, 'RPNS', r.RPNS, 'INC', r.INC, ...
                'g0', NaN);
            if isfield(r, 'g0'), varargout{1}.g0 = r.g0; end   % apertura inicial (modelo Carhuac)

        case 'cerrar'
            cierre = [];  %#ok<NASGU>  dispara el onCleanup (cierra el .slx)
            cfg = [];  u = [];

        otherwise
            error('puente_python: accion "%s" no reconocida (abrir | evaluar | cerrar).', accion);
    end
end


function base = mezclar(base, extra)
% Copia los campos de 'extra' sobre 'base'; los structs se mezclan recursivamente.
    for k = fieldnames(extra)'
        c = k{1};
        if isstruct(extra.(c)) && isfield(base, c) && isstruct(base.(c))
            base.(c) = mezclar(base.(c), extra.(c));
        else
            base.(c) = extra.(c);
        end
    end
end
