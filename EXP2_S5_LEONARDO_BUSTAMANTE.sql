/*
--SE ASUME EJECUCION DE UNA VEZ, PARA MANTENER TABLA Y REGISTRO.   EJECUTAR Y VOLVER A COMENTAR 
--CREACION DE TABLA Y SECUENCIA PARA LISTADO DE ERRORES,ADEMÁS SE INSERTA UN REGISTRO DE EJEMPLO PARA LANZAR EXCEPCIONES

CREATE SEQUENCE id_error START WITH 1 INCREMENT BY 1;

CREATE TABLE error_log (3
    id_interno NUMBER(4) PRIMARY KEY,
    cod_error VARCHAR2(10) NOT NULL,
    fecha_ocurrencia DATE DEFAULT SYSDATE,
    descripcion_error VARCHAR2(100) NOT NULL
);

INSERT INTO TRANSACCION_TARJETA_CLIENTE VALUES('31021713767','6667','17/10/'||TO_CHAR(EXTRACT(YEAR FROM SYSDATE)),
    '4200','10','4410','102','1311');
*/





VAR b_fecha_ejecucion VARCHAR2(10);
EXEC :b_fecha_ejecucion := TO_CHAR(SYSDATE,'YYYY-MM-DD');

DECLARE
    --DECLARACION DE EXCEPCION NO PREDEFINIDA
    e_not_null_exception EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_not_null_exception,-1400);

    --DECLARACION DE EXCEPCION PERSONALIZADA
    e_monto_invalido EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_monto_invalido, -20005);
    
    --VARIABLES PARA ALMACENAR LOS MONTOS MINIMO Y MAXIMO DE LOS TRAMOS DE APORTE SBIF
    v_tramo_min tramo_aporte_sbif.tramo_inf_av_sav%TYPE;
    v_tramo_max tramo_aporte_sbif.tramo_sup_av_sav%TYPE;

    --VARIABLES PARA ALMACENAR CODIGO Y MENSAJE DE ERROR EN LAS EXCEPCIONES
    v_cod_error VARCHAR2(10);
    v_mensaje_error VARCHAR2(100);

    --DECLARACION DE ARRAY Y VARIABLE PARA ALMACENAR LOS TIPOS DE TRANSACCION
    Type t_tipos IS VARRAY(3) OF NUMBER(3);
    v_tipos t_tipos := t_tipos();
    
    --variables para control de transacciones y excepciones
    v_contador_ocurrencias NUMBER(4);
    v_contador_ocurrencias_res NUMBER(4);
    v_contador_detalles NUMBER(4);
    v_contador_resumen NUMBER(4);
    v_coincidencia_datos BOOLEAN;
    
    --variables para manejo de datos
    v_anio_actual NUMBER(4);
    v_porc_aporte NUMBER(1);
    v_aporte_sbif detalle_aporte_sbif.aporte_sbif%TYPE;
    v_aporte_res_sbif resumen_aporte_sbif.aporte_total_abif%TYPE;
    
    
    --CURSOR PARA MANEJO DE MONTOS DE TRANSACCIONES Y PUNTOS
    --se agrupa por mes-a?o , tipo transaccion y codigo de transaccion. (solo obtiene tipo; avances y super avances)
   CURSOR c_res_sbif(p_anio_actual NUMBER) IS 
   SELECT
        TO_CHAR(ttc.fecha_transaccion,'MMYYYY') AS MES_ANIO,
        ttt.nombre_tptran_tarjeta AS NOMBRE_TIPO ,
        SUM(ttc.monto_total_transaccion) AS MONTO_TRAN
    FROM transaccion_tarjeta_cliente ttc
    INNER JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta 
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = p_anio_actual
    GROUP BY TO_CHAR(ttc.fecha_transaccion,'MMYYYY'),ttt.nombre_tptran_tarjeta,ttt.cod_tptran_tarjeta
    HAVING ttt.cod_tptran_tarjeta IN (v_tipos(2),v_tipos(3));

        
    
    --CURSOR MANEJO DE DETALLE DE TRANSACCIONES Y DATOS DEL USUARIO.
    -- el monto de transaccion obtenido incluye el recargo de interes y corresponde al a?o actual al proceso de ejecucion
    CURSOR c_det_sbif IS
        SELECT 
            c.numrun,
            c.dvrun,
            tc.nro_tarjeta,
            ttc.nro_transaccion,
            ttc.fecha_transaccion,
            ttt.nombre_tptran_tarjeta,
            ttc.monto_total_transaccion
        FROM cliente c    
        INNER JOIN tipo_cliente tic ON c.cod_tipo_cliente = tic.cod_tipo_cliente 
        INNER JOIN tarjeta_cliente tc ON c.numrun = tc.numrun 
        INNER JOIN transaccion_tarjeta_cliente ttc ON tc.nro_tarjeta = ttc.nro_tarjeta
        INNER JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_actual AND 
            ttt.cod_tptran_tarjeta IN (v_tipos(2),v_tipos(3));
    
    
    --record para recibir datos del cursor para detalles sbif
    TYPE t_detalles IS RECORD(
        numrun cliente.numrun%TYPE,
        dvrun cliente.dvrun%TYPE,
        nro_tarjeta tarjeta_cliente.nro_tarjeta%TYPE,
        nro_transaccion transaccion_tarjeta_cliente.nro_transaccion%TYPE,
        fecha_transaccion transaccion_tarjeta_cliente.fecha_transaccion%TYPE,
        tipo_transaccion tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
        monto_total_transaccion transaccion_tarjeta_cliente.monto_total_transaccion%TYPE
        );
    
    --variable de tipo record para cursor detalles sbif   
    r_detalles t_detalles;
    
    --variable para cursor resumen de transacciones
    v_reg_res_sbif c_res_sbif%ROWTYPE;
    
    
BEGIN
    --OBTENCION DEL TRAMO MINIMO Y MAXIMO DE LOS TRAMOS DE APORTE SBIF
     SELECT 
        MIN(tramo_inf_av_sav),
        MAX(tramo_sup_av_sav)
    INTO
        v_tramo_min,
        v_tramo_max
    FROM tramo_aporte_sbif;


    --carga de datos en varray para tipos de transaccion
    SELECT 
        cod_tptran_tarjeta 
    BULK COLLECT INTO v_tipos   
    FROM tipo_transaccion_tarjeta;
    
    --inicializacion de variables
    v_contador_ocurrencias := 0;
    v_contador_ocurrencias_res := 0;
    v_contador_detalles :=0;
    v_contador_resumen :=0;
    v_coincidencia_datos := FALSE;
    v_anio_actual := EXTRACT(YEAR FROM TO_DATE(:b_fecha_ejecucion,'YYYY-MM-DD'));
    
    
    --TRUNCADO DE TABLAS 
    EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_aporte_sbif';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE resumen_aporte_sbif';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE error_log';
    
    --PUNTO DE GUARDADO PARA VOLVER EN CASO DE FALLAS
    SAVEPOINT inicio_proceso;
    
    --apertura de cursor e inicio de bloque loop
    OPEN c_det_sbif;
    LOOP
        FETCH  c_det_sbif INTO r_detalles;
        EXIT WHEN c_det_sbif%NOTFOUND;
        
        
       
    /*obtencion de tramo de aporte y calculo del aporte sbif, en caso de que el MONTO_TRANSACCION no quede dentro de ningun rango
    lanzará y capturará la excepcion NO_DATA_FOUND la cuál será controlada e ingresada en la tabla error log. AL ser la tabla destino 
    DETALLE_APORTE_SBIF NOT NULL serían viables 2 caminos; cancelar la insercion de datos o asignar valor 0 al aporte lo cual habria 
    que plantearselo al cliente.
    El monto se calcula multiplicando el monto por el porcentaje de aporte*/
    BEGIN
        SELECT porc_aporte_sbif
        INTO v_porc_aporte    
        FROM tramo_aporte_sbif    
        WHERE r_detalles.monto_total_transaccion 
        BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;

        v_aporte_sbif := r_detalles.monto_total_transaccion * (v_porc_aporte/100);
        
        /* La excepcion es capturada y se obtiene el codigo y mensaje para ser almacenado en una tabla de registro, el dato en este caso 
        no se procesara por lo cuál con CONTINUE se saltara a la próxima iteracion del fetch*/
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
            v_cod_error := SQLCODE;
            v_mensaje_error := SUBSTR(SQLERRM,1,100);
            v_aporte_sbif := NULL;
            INSERT INTO error_log VALUES (id_error.NEXTVAL,v_cod_error,SYSDATE,v_mensaje_error);

            v_contador_ocurrencias := v_contador_ocurrencias + 1;
            CONTINUE; 
    END;

        
    --INSERCION DE DATOS EN LA TABLA 
    BEGIN
        INSERT INTO detalle_aporte_sbif
        VALUES(r_detalles.numrun,r_detalles.dvrun,r_detalles.nro_tarjeta,r_detalles.nro_transaccion,
            r_detalles.fecha_transaccion,r_detalles.tipo_transaccion,r_detalles.monto_total_transaccion,v_aporte_sbif);
    
        v_contador_detalles := v_contador_detalles + 1;
   
     
    /* Control de excepciones, en este caso se controla específicamente duplicacion de claves primarias, not null y se agrega when others 
    en caso de producirse otro tipo. En caso de producirse una excepcion esta se controla, se registra y se aumenta un contador, luego 
    salta hasta la próxima iteracion*/
        EXCEPTION
            WHEN e_not_null_exception THEN
                v_cod_error := SQLCODE;
                v_mensaje_error := SUBSTR(SQLERRM,1,100);
                INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                v_contador_ocurrencias := v_contador_ocurrencias +1;
                CONTINUE;
            WHEN DUP_VAL_ON_INDEX THEN  
                v_cod_error := SQLCODE;
                v_mensaje_error := SUBSTR(SQLERRM,1,100);
                INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                v_contador_ocurrencias := v_contador_ocurrencias +1;
                CONTINUE;
            WHEN OTHERS THEN        
                v_cod_error := SQLCODE;
                v_mensaje_error := SUBSTR(SQLERRM,1,100);
                INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                v_contador_ocurrencias := v_contador_ocurrencias +1;
                CONTINUE;
        END;        
    --fin del primer cursor y cierre de loop    
    END LOOP;
    
    
    /*confirmacion de inserciones en tabla vs procesamiento, si coincide se cambia el estado de variable booleana 
    para ser utilizada como confirmacion del primer proceso del bloque*/
    IF v_contador_detalles + v_contador_ocurrencias = c_det_sbif%ROWCOUNT THEN
        v_coincidencia_datos := TRUE;  
    END IF;
    
     CLOSE c_det_sbif;
     
     
     
     
     
     
     
     
     
     
     --PROCESAMIENTO SEGUNDA TABLA ______________________________________________________________________________
     -- apertura de segundo cursor e inicio de ciclo loop
     OPEN c_res_sbif(v_anio_actual);
     LOOP
        FETCH c_res_sbif INTO v_reg_res_sbif;
        EXIT WHEN c_res_sbif%NOTFOUND;
              
        /*CONTROL DE EXCEPCION PERSONALIZADA, EN ESTE CASO ABORDAREMOS EL CONTROL DEL TRAMO DE OTRA MANERA: SI EL MONTO DE LA TRANSACCION
        NO COINCIDE CON LOS LIMITES MINIMOS Y MAXIMOS DE LOS TRAMOS DE APORTE SE LANZARÁ LA EXCEPCION MONTO_INVALIDO, SE REGISTRARA EL
        CODIGO, MENSAJE Y SE SUMARÁ UNA OCURRENCIA AL CONTADOR DE EXCEPCIONES*/        
        BEGIN
            IF v_reg_res_sbif.monto_tran > v_tramo_max OR v_reg_res_sbif.monto_tran < v_tramo_min THEN 
                RAISE_APPLICATION_ERROR(-20005,'El monto de la transaccion no es valido');
            END IF;
                       
            EXCEPTION 
                WHEN e_monto_invalido THEN
                     v_cod_error :=  SQLCODE;
                     v_mensaje_error := 'Monto de la transaccion fuera de rango';
                    INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                    v_contador_ocurrencias_res := v_contador_ocurrencias_res +1;
                    CONTINUE;
        END;
                
                
                
         --OBTENCION DEL PORCENTAJE Y CALCULO DE APORTE SBIF
        SELECT 
            porc_aporte_sbif
        INTO v_porc_aporte    
        FROM tramo_aporte_sbif    
        WHERE v_reg_res_sbif.monto_tran BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
        
        v_aporte_res_sbif := v_reg_res_sbif.monto_tran * (v_porc_aporte/100);
                      
        
        /*BLOQUE PARA INSERCION DE DATOS
        SE CONTROLA INSERCION DE VALORES NULOS, DUPLICIDAD DE CLAVES PRIMARIAS Y WHEN OTHERS PARA DEMÁS EXCEPCIONES
        SE REGISTRAN CODIGO Y MENSAJE DE ERROR CON LA FECHA DE LA OCURRENCIA MAS UN CORRELATIVO AUTOMATICO CON INCREMENTO
        DE 1, SALTA HASTA LA PROXIMA ITERACION Y AUMENTA UN CONTADOR.*/
        BEGIN
            INSERT INTO resumen_aporte_sbif
            VALUES(v_reg_res_sbif.mes_anio,v_reg_res_sbif.nombre_tipo,v_reg_res_sbif.monto_tran,v_aporte_res_sbif);
            
            EXCEPTION
            WHEN e_not_null_exception THEN
                v_cod_error := SQLCODE;
                v_mensaje_error := SUBSTR(SQLERRM,1,100);
                INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                v_contador_ocurrencias_res := v_contador_ocurrencias_res +1;
                CONTINUE;
            WHEN DUP_VAL_ON_INDEX THEN  --EXCEPCION PREDEFINIDA
                v_cod_error := SQLCODE;
                v_mensaje_error := SUBSTR(SQLERRM,1,100);
                INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                v_contador_ocurrencias_res := v_contador_ocurrencias_res +1;
                CONTINUE;
            WHEN OTHERS THEN        
                v_cod_error := SQLCODE;
                v_mensaje_error := SUBSTR(SQLERRM,1,100);
                INSERT INTO error_log VALUES(id_error.NEXTVAL,v_cod_error, sysdate, v_mensaje_error);
                v_contador_ocurrencias_res := v_contador_ocurrencias_res +1;
                CONTINUE;
        END;
        v_contador_resumen := v_contador_resumen + 1;
        
    -- fin del segundo bloque pl/sql , cierre de ciclo y cursor    
    END LOOP;
    
    -- condicion para verificar cantidad de filas procesadas vs las insertadas
    IF v_contador_resumen + v_contador_ocurrencias_res = c_res_sbif%ROWCOUNT AND v_coincidencia_datos = TRUE THEN
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('Filas ingresadas correctamente');
    ELSE DBMS_OUTPUT.PUT_LINE('No se ha podido ingresar los registros');
        ROLLBACK TO inicio_proceso;
    END IF;
    
    CLOSE c_res_sbif;
    
END;
/


--SELECT SIMPLE PARA VISUALIZACION DE DATOS CARGADOS EN TABLAS 
SELECT *
FROM detalle_aporte_sbif
ORDER BY fecha_transaccion,numrun;

SELECT *
FROM resumen_aporte_sbif
ORDER BY mes_anno;

SELECT * 
FROM error_log;
