function u = utils()
%UTILS Coleccion de funciones auxiliares del Modelo Propio PR-21, todas en
%   un solo archivo para que cada central pueda adaptarlo sin tener que
%   tocar una estructura de carpetas/archivos multiple.
%
%   ESTE ARCHIVO ES UNA PLANTILLA DE REFERENCIA, NO UN PRODUCTO TERMINADO.
%   La idea es que sirva como RECOMENDACION de como estructurar el
%   scripting de cualquier Modelo Propio PR-21. Para que la parte que
%   conecta con Simulink tenga un ejemplo concreto (no solo teoria), se
%   incluye resuelta para una central de ejemplo ("CentralX", con 3
%   unidades) — no es la unica forma valida de resolverlo, y no debe
%   usarse sin adaptar. Esta dividido en dos partes bien diferenciadas:
%
%     1) FUNCIONES GENERALES — no dependen de ningun .slx en particular,
%        se pueden usar tal cual para cualquier central (leen el formato
%        estandar "Libro_RPF" que entrega el Centro de Despacho, aplican
%        los mismos umbrales de filtro que usa COES, y escriben el
%        reporte de salida).
%
%     2) FUNCIONES DE EJEMPLO — la parte que conecta con el modelo
%        Simulink (que senales exponerle, que senales leer de vuelta) es,
%        por naturaleza, especifica de cada .slx: nombres de bloques
%        "From Workspace", variables que pida su callback InitFcn,
%        nombres de las senales de salida, numero de unidades, etc. Lo
%        que hay en esta plantilla para esa parte es el resultado de
%        adaptarla a un modelo real de 3 unidades (aqui llamado
%        "CentralX" a modo de ejemplo, incluye hallazgos que solo
%        aparecieron corriendola contra ese .slx real) — sirve como
%        EJEMPLO CONCRETO de como resolver ese tipo de dependencias, pero
%        cada central nueva debe reescribir esas funciones revisando su
%        propio .slx (Model Properties > Callbacks, puertos de entrada y
%        salida del modelo).
%
%   Uso desde main.m:
%       u = utils();
%       datos = u.cargar_libro_rpf(archivo);
%       estado = u.validar_unidades(datos, cfg);
%       ...
%
%   Por que un struct de function handles y no un archivo por funcion:
%   MATLAB solo permite UNA funcion "publica" por archivo (el resto queda
%   privado a ese archivo). Devolver un struct con un handle por cada
%   funcion es el patron estandar para exponer varias funciones desde un
%   unico .m — asi cada central puede tener su propio utils.m con las
%   funciones que realmente necesita (mas, menos, o distintas a las de
%   este ejemplo) sin cambiar la forma en que main.m las llama.

    % --- Generales: normalmente no hace falta tocarlas ---
    u.cargar_libro_rpf    = @cargar_libro_rpf;
    u.validar_unidades    = @validar_unidades;
    u.guardar_salida_mat  = @guardar_salida_mat;
    u.fila_no_operativo   = @fila_no_operativo;
    u.fila_filtro_no_evaluable = @fila_filtro_no_evaluable;
    u.fila_error_modelo   = @fila_error_modelo;
    u.construir_fila      = @construir_fila;
    u.exportar_resultados = @exportar_resultados;

    % --- Ejemplo (CentralX): reescribir para cada .slx nuevo ---
    u.preparar_entradas   = @preparar_entradas;
    u.evaluar_pr21        = @evaluar_pr21;
    u.evaluar_escalon     = @evaluar_escalon;
end


%% ==========================================================================
%  1) FUNCIONES GENERALES — reutilizables para cualquier central
%% ==========================================================================

function datos = cargar_libro_rpf(rutaCsv)
%CARGAR_LIBRO_RPF Lee un CSV formato "Libro_RPF" exportado por el Centro
%   de Despacho.
%
%   Generica: el formato de este CSV lo define COES por igual para todas
%   las centrales, no depende del modelo de ninguna empresa.
%
%   Replica la logica de validador/lector_libro_rpf.py (proyecto Python):
%   solo usa las primeras 2*nEquipos columnas de datos como P/F. Las
%   columnas que el CDA agrega despues de esas se exponen tal cual en
%   datos.auxiliares (sin interpretar) — normalmente son datos de
%   consistencia propios de esa fuente, pero en centrales URS (regulacion
%   secundaria) el CDA trae ahi pares [Consigna_MW, StatusAGC] por unidad
%   (StatusAGC: 1=regulando, 0=no) — ver "Centrales con Unidad de
%   Regulacion Secundaria (URS)" en README.md.
%
%   Formato esperado (3 filas de cabecera + datos):
%     fila1: Codigos,      cod1, cod1, cod2, cod2, ...
%     fila2: Filtro/Hora,  tipo1, seg1, tipo2, seg2, ...
%     fila3: (vacio/Consistencia), ...
%     fila4+: idx, Pot1, Frec1, Pot2, Frec2, ..., [auxiliares...]
%
%   Salida (struct): codigos, tipoOriginal, segundoInicio, P, F,
%                     auxiliares, nMuestras, archivo

    fid = fopen(rutaCsv, 'r');
    if fid == -1
        error('No se pudo abrir %s', rutaCsv);
    end
    filaCodigos  = strsplit(strtrim(fgetl(fid)), ',');
    filaTipoHora = strsplit(strtrim(fgetl(fid)), ',');
    fgetl(fid);   % tercera fila (Consistencia / vacia) — no se usa aqui
    fclose(fid);

    codigosTexto  = filaCodigos(2:end);
    codigosNum    = cellfun(@(s) round(str2double(s)), codigosTexto);
    codigosUnicos = unique(codigosNum, 'stable');
    nEquipos      = numel(codigosUnicos);

    tipoHora = cellfun(@str2double, filaTipoHora(2:end));

    raw = readmatrix(rutaCsv, 'NumHeaderLines', 3);
    auxiliares = raw(:, 2 + 2*nEquipos:end);   % lo que venga despues de P/F, sin interpretar aqui
    raw = raw(:, 2:1 + 2*nEquipos);            % col.1 es el indice de segundo, se descarta

    datos = struct();
    datos.codigos       = codigosUnicos;
    datos.tipoOriginal  = tipoHora(1:2:2*nEquipos);
    datos.segundoInicio = tipoHora(2:2:2*nEquipos);
    datos.P             = raw(:, 1:2:end);
    datos.F             = raw(:, 2:2:end);
    datos.auxiliares    = auxiliares;
    datos.nMuestras     = size(raw, 1);
    datos.archivo       = rutaCsv;
end


%% ------------------------------------------------------------------------
function estado = validar_unidades(datos, cfg)
%VALIDAR_UNIDADES Replica diagnostico_filtros.py (proyecto Python): por
%   cada equipo y cada filtro (1/2/3), verifica potencia estable (+/-5%)
%   y los porcentajes c3/c4/c5 contra sus umbrales.
%
%   Generica: los umbrales de los filtros y RA los define COES por igual
%   para todas las centrales (ver cfg.filtros, cfg.RA en config_modelo.m).
%
%   estado.operativo     — false si TODAS las unidades reportan potencia 0
%   estado.estadosUnidad — 1x nEquipos logical, unidad operando o no
%   estado.porEquipo(i,f) — struct por equipo y filtro: cumple, c3, c4, c5,
%                           potenciaEstable
%
%   NOTA — validaciones ADICIONALES propias de tu modelo: esta funcion solo
%   aplica los umbrales que COES define por igual para todas las centrales.
%   Si la topologia de tu modelo lo requiere (ej. varias unidades agregadas
%   a una sola central, donde el filtro de potencia estable puede pasar a
%   nivel central aunque una unidad individual este en plena rampa de
%   carga/descarga), agrega esa validacion extra en tu copia de esta
%   funcion o en preparar_entradas, y documentala explicitamente en tu
%   Informe de Sustento — ver "Validaciones adicionales especificas de tu
%   modelo" en README.md. COES no asume ningun control que no este
%   declarado ahi.

    nEquipos = numel(datos.codigos);

    estado = struct();
    estado.operativo     = any(datos.P(:) ~= 0);
    estado.estadosUnidad = any(datos.P ~= 0, 1);

    plantillaFiltro = struct('cumple', false, 'c3', NaN, 'c4', NaN, 'c5', NaN, ...
                              'potenciaEstable', false, ...
                              'muestrasInsuficientes', true);
    estado.porEquipo = repmat(repmat(plantillaFiltro, 1, 3), nEquipos, 1);

    if ~estado.operativo
        return
    end

    [Min1, Min2, Max1, Max2] = limites_frecuencia(cfg.Estatismo, cfg.RA, cfg.BM);

    for i = 1:nEquipos
        for f = 1:numel(cfg.filtros)
            ventana = cfg.filtros(f).ventana;
            if datos.nMuestras < ventana
                continue   % queda marcado como muestrasInsuficientes=true
            end

            P = datos.P(1:ventana, i);
            F = datos.F(1:ventana, i);

            refP            = P(1);
            potenciaEstable = refP ~= 0 && all(abs(P - refP) <= 0.05 * refP);

            c3 = sum(F >= Min2 & F < Min1) / ventana;
            c4 = sum(F > Max1  & F <= Max2) / ventana;
            c5 = sum(F < Min2  | F > Max2)  / ventana;

            cumple = potenciaEstable ...
                     && c3 > cfg.filtros(f).umbral && c4 > cfg.filtros(f).umbral && c5 < 0.02;

            estado.porEquipo(i, f) = struct('cumple', cumple, 'c3', c3, 'c4', c4, 'c5', c5, ...
                'potenciaEstable', potenciaEstable, ...
                'muestrasInsuficientes', false);
        end
    end
end


%% ------------------------------------------------------------------------
function guardar_salida_mat(tiempo, potencia, archivoOrigen, rutaSalida)
%GUARDAR_SALIDA_MAT Escribe el archivo .mat de salida en el formato
%   OFICIAL que exige COES (ver "FORMATO DE SALIDAS" en
%   references/Plantilla_Informe de Sustento.docx): dos columnas, tiempo
%   (segundos) y potencia de salida del modelo. Genérica: no depende de
%   ningún .slx en particular, solo de los vectores que le pases.
%
%   'tiempo' y 'potencia' deben venir de las funciones de ejemplo de la
%   seccion 2 (evaluar_pr21 en este caso) — ahi es donde se sabe que
%   senal de Simulink es "la potencia de salida del modelo".

    if ~exist(rutaSalida, 'dir')
        mkdir(rutaSalida);
    end
    [~, nombreBase] = fileparts(archivoOrigen);
    destino = fullfile(rutaSalida, [nombreBase '.mat']);

    salida = [tiempo(:), potencia(:)];  %#ok<NASGU>
    save(destino, 'salida', '-v7');
    fprintf('    [salida .mat] %s\n', destino);
end


%% ------------------------------------------------------------------------
function fila = fila_no_operativo(datos, cfg, estado) %#ok<INUSD>
%FILA_NO_OPERATIVO Fila de resultado cuando TODAS las unidades reportan
%   potencia 0 (central fuera de servicio en esa ventana). No se simula,
%   se marca con codigos especiales (misma convencion del original:
%   4 = "no se encontro periodo", 5 = "no opero").
%
%   OJO: esta tabla (y construir_fila/exportar_resultados) NO es el
%   entregable oficial — el formato de salida que exige COES es el .mat
%   de guardar_salida_mat. Esta tabla es un resumen interno (R2, RPNS,
%   INC por archivo) util como insumo para llenar las tablas de
%   comparacion del "Informe de Sustento"
%   (references/Plantilla_Informe de Sustento.docx: Pruebas 1-3 vs Modelo
%   Estandar, Pruebas 4-6 vs Modelo Homologado). Generica en su logica; el
%   set de columnas (nombres_columnas, al final de este archivo) es un
%   esquema de trabajo propio, no un estandar oficial de COES.

    nEquipos       = numel(datos.codigos);
    filtroEspecial = 5;

    % Se acumula en un cell y se concatena una sola vez al final (mas
    % eficiente que crecer una table() fila por fila, y evita ademas un
    % problema de vertcat contra table() vacia presente en Octave/tablicious).
    filas = cell(1, nEquipos);
    for i = 1:nEquipos
        filas{i} = table(datos.codigos(i), -100000, -100000, -1000, -1000, -1000, ...
            cfg.PmaxX(i), cfg.PminX(i), -1000, -1000, -1000, filtroEspecial, ...
            datos.segundoInicio(i), datos.tipoOriginal(i), -1000, -1000, ...
            string(datos.archivo), 'VariableNames', nombres_columnas());
    end
    fila = vertcat(filas{:});
end


%% ------------------------------------------------------------------------
function fila = fila_filtro_no_evaluable(datos, cfg) %#ok<INUSD>
%FILA_FILTRO_NO_EVALUABLE Fila de resultado cuando el CDA marca el archivo
%   con Filtro=4 en el Libro_RPF (fila "Filtro/Hora", B2): no encontro un
%   periodo evaluable para esta ventana. A diferencia de Filtro=5
%   (fila_no_operativo), aqui los datos de P/F vienen en 0 porque NO hay
%   medicion real que reportar — no porque la central estuviera parada
%   durante un periodo que si era evaluable. Ambos casos producen datos
%   identicos (todo en 0), por eso NO se pueden distinguir mirando
%   estado.operativo: hay que leer el Filtro que asigno el CDA.
%
%   Regla de negocio: RPNS=0, INC=0 (distinto del -1000 de Filtro=5).

    codigo = datos.codigos(1);
    filtroEspecial = 4;

    fila = table(codigo, -100000, -100000, -1000, -1000, -1000, ...
        cfg.PmaxX(1), cfg.PminX(1), -1000, 0, 0, filtroEspecial, ...
        datos.segundoInicio(1), datos.tipoOriginal(1), -1000, -1000, ...
        string(datos.archivo), 'VariableNames', nombres_columnas());
end


%% ------------------------------------------------------------------------
function fila = fila_error_modelo(datos, cfg) %#ok<INUSD>
%FILA_ERROR_MODELO Fila de resultado cuando el Modelo Propio (caja negra:
%   preparar_entradas/sim/evaluar_pr21) lanza un error durante la prueba
%   de correlacion de un archivo. Se usa en main.m para que un fallo del
%   modelo de la central no tumbe el resto del lote, y para que ese fallo
%   quede trazable en el reporte como responsabilidad del agente
%   (Filtro=6), en vez de perderse en un stack trace de consola.
%
%   El mensaje de error (ME.message en main.m) no se guarda en esta tabla
%   — no hay columna de texto libre en el esquema — queda en el log de la
%   corrida (ver 'diary' en main.m) para diagnostico.

    codigoErrorModelo = 6;
    codigo = datos.codigos(1);

    fila = table(codigo, cfg.Estatismo, cfg.BM * 1000, -1000, -1000, -1000, ...
        sum(cfg.PmaxX), min(cfg.PminX), -1000, -1000, -1000, codigoErrorModelo, ...
        datos.segundoInicio(1), datos.tipoOriginal(1), -1000, -1000, ...
        string(datos.archivo), 'VariableNames', nombres_columnas());
end


%% ------------------------------------------------------------------------
function fila = construir_fila(datos, cfg, metricas)
%CONSTRUIR_FILA Fila de resultado tras una corrida completa (correlacion
%   +/- escalon). Estructura generica de acumulacion de resultados.
%
%   Nota: aqui se reporta una sola fila por archivo (codigo del primer
%   equipo). Si tu central requiere una fila por unidad, replicar el
%   patron de fila_no_operativo (un table() por cada i en datos.codigos).
%
%   Centrales URS (cfg.esURS=true, ver README.md "Centrales con Unidad de
%   Regulacion Secundaria"): el valor que normalmente va en Pref se
%   reporta en BasePoint en su lugar, y Cond_AGC indica si el equipo(1)
%   estuvo regulando (AGC=1) durante TODA la ventana evaluada.

    codigo = datos.codigos(1);

    if ~isfield(metricas, 'RPNS')
        % Regla de negocio: si llegamos aqui es porque el Filtro del CDA
        % era 1/2/3 (periodo evaluable) pero R2 no supero cfg.umbralR2 —
        % no se evalua la prueba de escalon y se considera cumplida por
        % defecto (RPNS=100%, INC=1). Los casos Filtro=4/5 (sin periodo
        % evaluable / central no operativa) NUNCA llegan aqui — se
        % resuelven antes, en fila_filtro_no_evaluable/fila_no_operativo.
        metricas.RPNS = 100;
        metricas.INC  = 1;
        metricas.Pref = 0;
    end

    prefValor      = metricas.Pref;
    basePointValor = -1000;
    condAGC        = -1000;

    if isfield(cfg, 'esURS') && cfg.esURS
        basePointValor = prefValor;
        prefValor      = -1000;

        tipoFiltro = datos.tipoOriginal(1);
        if ismember(tipoFiltro, [1, 2, 3]) && size(datos.auxiliares, 2) >= 2
            ventana = cfg.filtros(tipoFiltro).ventana;
            if datos.nMuestras >= ventana
                agcEquipo1 = datos.auxiliares(1:ventana, 2);   % columna par = AGC del equipo 1
                condAGC = double(all(agcEquipo1 == 1));
            end
        end
    end

    fila = table(codigo, cfg.Estatismo, cfg.BM * 1000, -1000, prefValor, ...
        metricas.PsimuladaMW, sum(cfg.PmaxX), min(cfg.PminX), metricas.R2, ...
        metricas.RPNS, metricas.INC, datos.tipoOriginal(1), datos.segundoInicio(1), ...
        0, basePointValor, condAGC, string(datos.archivo), ...
        'VariableNames', nombres_columnas());
end


%% ------------------------------------------------------------------------
function exportar_resultados(resultados, rutaSalida)
%EXPORTAR_RESULTADOS Escribe la tabla consolidada de resultados a CSV.
%   Generica: no depende de ningun .slx.

    if ~exist(rutaSalida, 'dir')
        mkdir(rutaSalida);
    end
    destino = fullfile(rutaSalida, 'Resultados_Evaluacion_PR21.csv');
    writetable(resultados, destino);
    fprintf('Resultados guardados en %s\n', destino);
end


%% ==========================================================================
%  2) FUNCIONES DE EJEMPLO — reescribir segun el .slx de tu central
%
%  IMPORTANTE — CONFIDENCIALIDAD: el PATRON/CONCEPTO de esta seccion se
%  valido corriendo contra un modelo real de 3 unidades (los hallazgos de
%  la nota de abajo son reales), pero los NOMBRES de variables, la tabla
%  de configuracion de unidades, y las constantes numericas que aparecen
%  aqui son EJEMPLOS ILUSTRATIVOS inventados para esta plantilla — no son
%  los nombres/valores reales de ningun modelo de ninguna empresa. Esta
%  plantilla la va a ver mas de una central, asi que deliberadamente NO
%  reproduce la implementacion exacta de ningun modelo especifico. Tu
%  .slx va a tener sus propios nombres de senal y su propia logica de
%  InitFcn (si tiene) — descubrelos revisando tu modelo, no copiando los
%  de aqui.
%
%  Cosas que vas a tener que revisar/reemplazar para tu .slx:
%    - Cuantas unidades expone el modelo y como se llaman sus senales de
%      entrada ("From Workspace") y salida.
%    - Si el modelo tiene un callback InitFcn (Model Properties >
%      Callbacks) que espere variables ya puestas en el workspace antes
%      de simular. Esto SI puede pasar (ya nos paso una vez con un modelo
%      real) y solo se detecta corriendo la simulacion real y leyendo el
%      mensaje de error — no asumas que tu .slx no lo necesita sin probarlo.
%    - La formula/instante exacto donde se lee la respuesta de la prueba
%      de escalon (TESC, TA) y la constante de la formula de INC — los
%      valores de aqui son ilustrativos, confirmalos contra el Anexo 3
%      del PR-21 vigente y/o tu propio modelo antes de usarlos.
%% ==========================================================================

function entradas = preparar_entradas(datos, cfg, modoTest, varargin)
%PREPARAR_ENTRADAS [EJEMPLO ILUSTRATIVO] Construye y expone al workspace
%   las senales que el modelo Simulink (.slx) espera encontrar.
%
%   Reemplaza el equivalente a un script de inicializacion propio de cada
%   central (que tipicamente depende de variables de workspace
%   compartidas implicitamente: modo de prueba, numero de ensayo, etc.)
%
%   modoTest = 1 -> prueba de correlacion: usa P/F medidos reales
%   modoTest = 2 -> prueba de escalon: usa el punto de consigna (setpoint)
%                   inicial de cada unidad; requiere 'Estados' (1x nEquipos)
%                   y 'P0Referencia' (1x nEquipos) — el P0 devuelto por la
%                   llamada con modoTest=1 de ESTE MISMO archivo. En un
%                   script tradicional de un solo archivo ese valor suele
%                   sobrevivir de forma implicita porque ambos modos
%                   corren en el mismo workspace de script; aqui, al ser
%                   funciones independientes, hay que pasarlo
%                   explicitamente entre llamadas (ver main.m).
%
%   REESCRIBIR PARA TU CENTRAL — esta funcion es un EJEMPLO ILUSTRATIVO,
%   los nombres de senal de abajo (Potencia_U1, Frecuencia_U1, ...) son
%   inventados para esta plantilla, no los de ningun .slx real. Expone
%   las senales al workspace de quien la llama (via assignin('caller',
%   ...)): reemplaza esta lista por los nombres reales de los bloques
%   "From Workspace" de TU modelo, y ajusta la cantidad de unidades.
%
%   ADEMAS del "From Workspace": el propio .slx puede traer un callback
%   InitFcn (Model Properties > Callbacks, invisible desde los .m) que se
%   ejecute al simular y que dependa de variables ya puestas en el
%   workspace ANTES de simular. Esto puede pasar (ya nos paso una vez
%   con un modelo real: el InitFcn fallaba con "Unrecognized function or
%   variable" hasta exponer esas variables) — solo se detecta corriendo
%   la simulacion real y leyendo el mensaje de error. Los nombres
%   'ModoPrueba'/'Operativa_U1'/'CodigoConfigUnidades' de aqui son,
%   otra vez, EJEMPLOS — revisa Model Properties > Callbacks > InitFcn de
%   tu propio .slx: puede no necesitar nada de esto, o necesitar
%   variables completamente distintas.

    p = inputParser;
    addParameter(p, 'Estados', true(1, numel(datos.codigos)));
    addParameter(p, 'P0Referencia', []);
    parse(p, varargin{:});
    estados      = p.Results.Estados;
    p0Referencia = p.Results.P0Referencia;

    n        = datos.nMuestras;
    tiempo   = (0:n-1)';
    nEquipos = numel(datos.codigos);

    if modoTest == 2 && isempty(p0Referencia)
        error(['preparar_entradas(modoTest=2) requiere ''P0Referencia'' — ' ...
               'pasa el entradas.P0 obtenido en la llamada con modoTest=1.']);
    end

    entradas        = struct();
    entradas.tiempo = tiempo;
    entradas.P      = cell(1, nEquipos);
    entradas.F      = cell(1, nEquipos);
    entradas.P0     = zeros(1, nEquipos);

    if modoTest == 1
        for i = 1:nEquipos
            entradas.P{i}  = datos.P(1:n, i) / cfg.PmaxX(i);
            entradas.F{i}  = datos.F(1:n, i) / 60;
            entradas.P0(i) = entradas.P{i}(1);
        end
        entradas.W0 = max(cellfun(@(f) f(1), entradas.F));

    elseif modoTest == 2
        for i = 1:nEquipos
            valorRef       = p0Referencia(i) * estados(i);
            entradas.P{i}  = valorRef * ones(n, 1);
            entradas.F{i}  = ones(n, 1);
            entradas.P0(i) = valorRef;
        end
    else
        error('modoTest debe ser 1 o 2');
    end

    % --- EJEMPLO ILUSTRATIVO: reemplazar por los nombres reales de tu .slx ---
    nombresP    = {'Potencia_U1', 'Potencia_U2', 'Potencia_U3'};
    nombresF    = {'Frecuencia_U1', 'Frecuencia_U2', 'Frecuencia_U3'};
    nombresSetP = {'Consigna_U1', 'Consigna_U2', 'Consigna_U3'};

    for i = 1:min(nEquipos, numel(nombresP))
        assignin('caller', nombresP{i}, entradas.P{i});
        assignin('caller', nombresF{i}, entradas.F{i});
        assignin('caller', nombresSetP{i}, entradas.P0(i));
    end
    assignin('caller', 'Tiempo_Sim', tiempo);

    % --- EJEMPLO ILUSTRATIVO: variables que podria pedir un InitFcn ---
    % Otro .slx puede no necesitar nada de este bloque.
    assignin('caller', 'ModoPrueba', modoTest);

    estadosNum = double(estados(:)');   % 1 = unidad operativa, 0 = fuera de servicio
    for i = 1:min(nEquipos, 3)
        assignin('caller', sprintf('Operativa_U%d', i), estadosNum(i));
    end
    if nEquipos == 3
        assignin('caller', 'CodigoConfigUnidades', codigo_config_unidades(estadosNum));
    end
end

function codigo = codigo_config_unidades(estadosNum)
%CODIGO_CONFIG_UNIDADES [EJEMPLO ILUSTRATIVO] Codifica que unidades estan
%   en servicio como un unico entero, por si el InitFcn de tu .slx
%   necesita saber la configuracion de unidades operativas con un solo
%   valor (esto SI se dio en un modelo real, con una tabla de
%   combinaciones propia de ese modelo — la codificacion de aqui es solo
%   UNA forma posible de resolverlo, no una copia de esa tabla).
%
%   Aqui se usa una codificacion binaria simple: bit i = 1 si la unidad i
%   esta operativa (ej. unidades 1 y 3 operativas -> 1*1 + 0*2 + 1*4 = 5).
%   Tu .slx puede no necesitar esto, o esperar otra codificacion —
%   revisa su InitFcn.
    pesos  = 2 .^ (0:numel(estadosNum)-1);
    codigo = sum(estadosNum(:)' .* pesos);
end


%% ------------------------------------------------------------------------
function metricas = evaluar_pr21(simOut, entradas, cfg, datos) %#ok<INUSD>
%EVALUAR_PR21 [EJEMPLO ILUSTRATIVO] Calcula R^2 entre la potencia simulada
%   y la potencia real medida (prueba de correlacion).
%
%   REESCRIBIR PARA TU CENTRAL: 'Pot_Simulada_Total' y 'Pot_Medida_Total'
%   son nombres de senal de salida INVENTADOS para este ejemplo, no los
%   de ningun .slx real. Tu modelo va a nombrar distinto sus senales de
%   salida (o exponer mas/menos unidades) — ajusta los nombres y la
%   formula de escalado a MW segun corresponda.
%
%   metricas.tiempoSerie / metricas.potenciaSerie quedan disponibles para
%   guardar_salida_mat (el .mat de salida oficial, ver esa funcion).

    Psimulada = obtener_senal(simOut, 'Pot_Simulada_Total');
    Preal     = obtener_senal(simOut, 'Pot_Medida_Total');

    r = corrcoef(Psimulada, Preal);

    metricas = struct();
    metricas.R2             = r(1, 2)^2;
    metricas.PsimuladaMW    = Psimulada(end) * sum(cfg.PmaxX);  % ajustar normalizacion/instante segun tu modelo
    metricas.tiempoSerie    = entradas.tiempo;
    metricas.potenciaSerie  = Psimulada * sum(cfg.PmaxX);       % serie completa, escalada a MW
end


%% ------------------------------------------------------------------------
function metricas = evaluar_escalon(simOut, entradas, cfg, metricas)
%EVALUAR_ESCALON [EJEMPLO ILUSTRATIVO] Calcula RPNS e INC a partir de la
%   prueba de escalon (modoTest==2).
%
%   REESCRIBIR PARA TU CENTRAL: 'Pot_Simulada_Total' es el nombre de
%   senal de salida INVENTADO para este ejemplo; TESC/TA (instante de
%   inicio del escalon y ventana de evaluacion) y la constante 'm' de la
%   formula de INC son VALORES ILUSTRATIVOS — confirmalos contra el
%   Anexo 3 del PR-21 vigente y/o el comportamiento real de tu modelo
%   antes de usarlos; no asumas que son correctos tal cual.

    TESC = 0;    % EJEMPLO — instante de inicio del escalon [s], confirmar
    TA   = 60;   % EJEMPLO — ventana de evaluacion de la respuesta [s], confirmar
    m    = 0.434;   % EJEMPLO — constante de la formula de INC, confirmar contra el Anexo 3 del PR-21

    Psim = obtener_senal(simOut, 'Pot_Simulada_Total');
    Pref = mean(entradas.P0);

    if metricas.R2 > cfg.umbralR2
        punto = Psim(TESC + TA + 1);
        RPNS  = 100 * max(1 - (punto - Pref) * 100 / (cfg.RA * Pref), 0);
    else
        RPNS  = 100;
        punto = 0;
        Pref  = 0;
    end

    metricas.RPNS  = RPNS;
    metricas.INC   = max(m * log(RPNS / 100) + 1, 0);
    metricas.Pref  = Pref;
    metricas.punto = punto;
end


%% ==========================================================================
%  Funciones privadas de soporte (no se exponen en el struct u.*)
%% ==========================================================================

function [Min1, Min2, Max1, Max2] = limites_frecuencia(Estatismo, RA, BM)
% Generica — formula normativa de bandas de frecuencia (COES).
    Dfmax = (60 * Estatismo * RA) / 10000 + BM;
    Min1 = 60 - BM + 0.01;
    Min2 = 60 - 1.2 * Dfmax;
    Max1 = 60 + BM - 0.01;
    Max2 = 60 + 1.2 * Dfmax;
end

function senal = obtener_senal(simOut, nombre)
% Generica — funciona para cualquier nombre de senal, solo la usan las
% funciones de ejemplo de la seccion 2.
    try
        senal = simOut.get(nombre);
    catch
        senal = evalin('caller', nombre);   % fallback: variable expuesta directo al workspace
    end
end

function nombres = nombres_columnas()
% Esquema de columnas del CSV de salida. Recomendado (mas completo que el
% de otros scripts existentes), pero ajustalo si COES define un esquema
% de reporte distinto como estandar oficial.
    nombres = {'Codigo', 'Estatismo', 'BM_Hz', 'Const_tiempo', 'Pref', 'P_60s', ...
               'Pmax', 'Pmin', 'correlacion', 'RPNS', 'Incumplimiento', 'Filtro', ...
               'Hora', 'Consistencia', 'BasePoint', 'Cond_AGC', 'Archivo'};
end
