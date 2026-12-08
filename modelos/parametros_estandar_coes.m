function par = parametros_estandar_coes(P, f, PEf, PMT, varargin)
%PARAMETROS_ESTANDAR_COES Condiciones iniciales del Modelo Estandar segun
%   la Metodologia COES (lamina "Estimacion de parametros", 2017):
%
%     BM = 0.05 Hz, %E = 5, R = %E*60/(100*PEf), T = 10 s,
%     Pref = promedio(P), Cinicial = Pref
%
%   Limites de saturacion (PR-21, Anexo 3, numeral 2.2):
%     Pmax_lim = Max(PEf, max(P)),  Pmin_lim = Min(PMT, min(P))
%
%   Entradas:
%     P    potencia medida [MW] (vector, 1 muestra/s)
%     f    frecuencia medida [Hz] (vector, misma longitud)
%     PEf  potencia efectiva [MW]
%     PMT  potencia minima tecnica [MW]
%   Opcionales (nombre/valor): 'BM', 'Estatismo', 'T', 'fn'
%
%   Salida: struct con TODAS las variables que pide Modelo_Estandar_COES.slx.
%   Para pasarlas al modelo ver aplicar_parametros (en probar_modelo_estandar.m).

    p = inputParser;
    addParameter(p, 'BM',        0.05);
    addParameter(p, 'Estatismo', 5);
    addParameter(p, 'T',         10);
    addParameter(p, 'fn',        60);
    parse(p, varargin{:});
    o = p.Results;

    P = P(:);  f = f(:);
    t = (0:numel(f)-1)';

    par = struct();
    par.f_in     = [t, f];
    par.fn       = o.fn;
    par.BM       = o.BM;
    par.R        = o.Estatismo * o.fn / (100 * PEf);   % [Hz/MW]
    par.T        = o.T;
    par.Pref     = mean(P);
    par.Cinicial = par.Pref;
    par.Pmax_lim = max(PEf, max(P));
    par.Pmin_lim = min(PMT, min(P));
    par.Tfin     = t(end);
end
