\set ON_ERROR_STOP on
begin;
update private.configuracion_integracion_no_disponibles set modo='pausada' where singleton;
commit;
