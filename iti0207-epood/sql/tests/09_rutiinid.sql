START TRANSACTION;
\ir 08_testiabi.sql
-- Andmemuudatuste funktsioonide lepingute ja kõrvalmõjude kontroll.
DO $kontroll$
DECLARE
    v_e_meil varchar;
    v_muutja integer;
    v_juhataja varchar;
    v_juhataja_id integer;
    v_id integer;
    v_tulemus varchar;
    v_nimi text;
    v_vana smallint;
    v_uus smallint;
    v_enne jsonb;
    v_kategooriad smallint[];
    v_rea_koht text;
BEGIN
    IF (SELECT count(*) FROM pg_proc AS p
        INNER JOIN pg_namespace AS n ON n.oid=p.pronamespace
        INNER JOIN pg_language AS l ON l.oid=p.prolang
        WHERE n.nspname='public'
          AND p.proname IN ('f_unusta_kaup','f_aktiveeri_kaup',
              'f_muuda_kaup_mitteaktiivseks','f_lopeta_kaup')
          AND l.lanname='sql' AND p.prosqlbody IS NOT NULL
          AND p.provolatile='v' AND p.prosecdef AND NOT p.proisstrict
          AND p.proconfig @> ARRAY['search_path=public, pg_temp']
          AND obj_description(p.oid,'pg_proc') IS NOT NULL)<>4 THEN
        RAISE EXCEPTION 'Funktsioonide keel, turvaomadused või kommentaarid on puudulikud';
    END IF;
    BEGIN
        SELECT i.e_meil,t.tootaja_id INTO v_e_meil,v_muutja
        FROM tootaja AS t INNER JOIN isik AS i USING (isik_id)
        INNER JOIN tootaja_rolli_omamine AS o USING (tootaja_id)
        INNER JOIN tootaja_roll AS r USING (tootaja_roll_id)
        WHERE r.kood='KAUBAHALDUR' AND o.lopu_aeg='infinity'
        ORDER BY t.tootaja_id FETCH FIRST 1 ROW ONLY;
        SELECT i.e_meil,t.tootaja_id INTO v_juhataja,v_juhataja_id
        FROM tootaja AS t INNER JOIN isik AS i USING (isik_id)
        INNER JOIN tootaja_rolli_omamine AS o USING (tootaja_id)
        INNER JOIN tootaja_roll AS r USING (tootaja_roll_id)
        WHERE r.kood='JUHATAJA' AND o.lopu_aeg='infinity'
        ORDER BY t.tootaja_id FETCH FIRST 1 ROW ONLY;
        SELECT kaup_id INTO v_id FROM kaup WHERE kauba_kood='APL001';
        PERFORM pg_temp.u9_aeg(p_id => v_id);

        SELECT f_aktiveeri_kaup(p_kauba_kood => 'APL001',p_e_meil => upper(v_e_meil)) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR NOT EXISTS (
            SELECT 1 FROM kaup AS k INNER JOIN kauba_seisundi_liik AS s USING (kauba_seisundi_liik_id)
            WHERE k.kaup_id=v_id AND s.kood=2 AND k.viimase_muutja_id=v_muutja
                AND k.viimase_muutm_aeg>k.reg_aeg) THEN
            RAISE EXCEPTION 'OP3 ei aktiveerinud kaupa ega registreerinud muutjat ja aega';
        END IF;
        SELECT f_muuda_kaup_mitteaktiivseks(p_kauba_kood => 'APL001',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR NOT EXISTS (
            SELECT 1 FROM kaup AS k INNER JOIN kauba_seisundi_liik AS s USING (kauba_seisundi_liik_id)
            WHERE k.kaup_id=v_id AND s.kood=3 AND k.viimase_muutja_id=v_muutja) THEN
            RAISE EXCEPTION 'OP4 ei muutnud kauba seisundit';
        END IF;
        SELECT f_aktiveeri_kaup(p_kauba_kood => 'APL001',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' THEN RAISE EXCEPTION 'OP3 peab lubama ka seisundit 3'; END IF;
        SELECT f_lopeta_kaup(p_kauba_kood => 'APL001',p_e_meil => v_juhataja) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR NOT EXISTS (
            SELECT 1 FROM kaup AS k INNER JOIN kauba_seisundi_liik AS s USING (kauba_seisundi_liik_id)
            WHERE k.kaup_id=v_id AND s.kood=4 AND k.viimase_muutja_id=v_juhataja_id) THEN
            RAISE EXCEPTION 'OP5 ei lõpetanud kaupa';
        END IF;

        FOR v_nimi,v_vana,v_uus IN SELECT a.nimi,a.vana,a.uus FROM (VALUES
            ('f_aktiveeri_kaup',1::smallint,2::smallint),
            ('f_muuda_kaup_mitteaktiivseks',2::smallint,3::smallint),
            ('f_lopeta_kaup',3::smallint,4::smallint)
        ) AS a(nimi,vana,uus)
        LOOP
            PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => v_vana);
            SELECT to_jsonb(k) INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,p_e_meil => $2)',v_nimi)
                INTO v_tulemus USING 'APL001','puuduv@example.invalid';
            IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
                SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION '% muutis kaupa puuduva töötajaga',v_nimi;
            END IF;
            UPDATE kauba_seisundi_liik SET on_aktiivne=FALSE WHERE kood=v_uus;
            PERFORM pg_temp.u9_viga(p_lause => format('SELECT public.%I(p_kauba_kood => %L,p_e_meil => %L)',
                v_nimi,'APL001',CASE v_nimi WHEN 'f_lopeta_kaup' THEN v_juhataja ELSE v_e_meil END),
                p_reegel => 'kaup_aktiivne_seisund');
            v_tulemus:=NULL;
            IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
                SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION '% kasutas mitteaktiivset sihtseisundit',v_nimi;
            END IF;
            UPDATE kauba_seisundi_liik SET on_aktiivne=TRUE WHERE kood=v_uus;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,p_e_meil => $2)',v_nimi)
                INTO v_tulemus USING 'PUUDUV',CASE v_nimi WHEN 'f_lopeta_kaup' THEN v_juhataja ELSE v_e_meil END;
            IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION '% leidis olematu kauba',v_nimi; END IF;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,p_e_meil => $2)',v_nimi)
                INTO v_tulemus USING 'APL001',CASE v_nimi WHEN 'f_lopeta_kaup' THEN v_juhataja ELSE v_e_meil END;
            IF v_tulemus IS DISTINCT FROM 'APL001' THEN RAISE EXCEPTION '% keeldus lubatud muutusest',v_nimi; END IF;
        END LOOP;

        FOR v_nimi,v_vana IN SELECT a.nimi,a.vana FROM (VALUES
            ('f_aktiveeri_kaup',4::smallint),
            ('f_muuda_kaup_mitteaktiivseks',1::smallint),
            ('f_muuda_kaup_mitteaktiivseks',4::smallint),
            ('f_lopeta_kaup',1::smallint)
        ) AS a(nimi,vana)
        LOOP
            PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => v_vana);
            SELECT to_jsonb(k) INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
            PERFORM pg_temp.u9_viga(p_lause => format('SELECT public.%I(p_kauba_kood => %L,p_e_meil => %L)',
                v_nimi,'APL001',CASE v_nimi WHEN 'f_lopeta_kaup' THEN v_juhataja ELSE v_e_meil END),
                p_reegel => 'kaup_seisundimuudatus');
            v_tulemus:=NULL;
            IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
                SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION '% lubas keelatud lähteoleku %',v_nimi,v_vana;
            END IF;
        END LOOP;
        -- Kaup on juba sihtseisundis: rida ei muudeta ja tulemus on NULL.
        FOR v_nimi,v_vana IN SELECT a.nimi,a.vana FROM (VALUES
            ('f_aktiveeri_kaup',2::smallint),
            ('f_muuda_kaup_mitteaktiivseks',3::smallint),
            ('f_lopeta_kaup',4::smallint)
        ) AS a(nimi,vana)
        LOOP
            PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => v_vana);
            SELECT to_jsonb(k) INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
            SELECT ctid::text INTO v_rea_koht FROM kaup WHERE kaup_id=v_id;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,p_e_meil => $2)',v_nimi)
                INTO v_tulemus USING 'APL001',CASE v_nimi WHEN 'f_lopeta_kaup' THEN v_juhataja ELSE v_e_meil END;
            IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
                SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id)
                OR v_rea_koht IS DISTINCT FROM (SELECT ctid::text FROM kaup WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION '% muutis juba sihtseisundis kaupa',v_nimi;
            END IF;
        END LOOP;
        PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => 1);
        SELECT array_agg(kauba_kategooria_id) INTO v_kategooriad
        FROM kauba_kategooria_omamine WHERE kaup_id=v_id;
        DELETE FROM kauba_kategooria_omamine WHERE kaup_id=v_id;
        SELECT to_jsonb(k) INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        PERFORM pg_temp.u9_viga(p_lause => format('SELECT f_aktiveeri_kaup(p_kauba_kood => %L,p_e_meil => %L)','APL001',v_e_meil),p_reegel => 'kaup_aktiveerimine');
        v_tulemus:=NULL;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
            SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP3 aktiveeris kategooriata kauba';
        END IF;
        INSERT INTO kauba_kategooria_omamine (kaup_id,kauba_kategooria_id)
        SELECT v_id,a.kood FROM unnest(v_kategooriad) AS a(kood);
        FOR v_vana IN SELECT unnest(ARRAY[2,3,4]::smallint[])
        LOOP
            PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => v_vana);
            PERFORM pg_temp.u9_viga(p_lause => format('SELECT f_unusta_kaup(p_kauba_kood => %L,p_e_meil => %L)','APL001',v_e_meil),p_reegel => 'kaup_kustutamine');
            v_tulemus:=NULL;
            IF v_tulemus IS NOT NULL OR NOT EXISTS (SELECT 1 FROM kaup WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION 'OP2 kustutas mitteootel kauba';
            END IF;
        END LOOP;
        SELECT f_unusta_kaup(p_kauba_kood => 'PUUDUV',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION 'OP2 tagastas olematu kauba'; END IF;
        PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => 1);
        IF NOT EXISTS (SELECT 1 FROM nutitelefon WHERE kaup_id=v_id)
            OR NOT EXISTS (SELECT 1 FROM kauba_variant WHERE kaup_id=v_id)
            OR NOT EXISTS (SELECT 1 FROM kauba_kategooria_omamine WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'Kustutamise kontroll vajab kõiki sõltuvaid ridu';
        END IF;
        SELECT f_unusta_kaup(p_kauba_kood => 'APL001',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR EXISTS (SELECT 1 FROM kaup WHERE kaup_id=v_id)
            OR EXISTS (SELECT 1 FROM nutitelefon WHERE kaup_id=v_id)
            OR EXISTS (SELECT 1 FROM kauba_variant WHERE kaup_id=v_id)
            OR EXISTS (SELECT 1 FROM kauba_kategooria_omamine WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP2 ei eemaldanud kaupa koos sõltuvate ridadega';
        END IF;
        RAISE EXCEPTION USING ERRCODE='ZT001',MESSAGE='Katsemuudatuste eemaldamine';
    EXCEPTION WHEN SQLSTATE 'ZT001' THEN NULL;
    END;
END;
$kontroll$;

-- Telefoni registreerimise, kahe tabeli muutmise ja versioonikontrolli katsetamine.
DO $telefon$
DECLARE
    v_e_meil varchar;
    v_oige_e_meil varchar;
    v_muutja integer;
    v_id integer;
    v_ver text;
    v_vana_ver text;
    v_tulemus varchar;
    v_kood varchar:='REG001';
    v_nimetus varchar:='Muudetud kontrolltelefon';
    v_hind numeric:=999;
    v_brand varchar:='APPLE';
    v_enne jsonb;
    v_telefon jsonb;
    v_algne jsonb;
    v_tabel text;
    v_kood_tekst text;
    v_seisund smallint;
    v_kitsendus text;
BEGIN
    IF (SELECT count(*) FROM pg_proc AS p INNER JOIN pg_namespace AS n ON n.oid=p.pronamespace
        INNER JOIN pg_language AS l ON l.oid=p.prolang
        WHERE n.nspname='public' AND p.proname IN ('f_registreeri_nutitelefon','f_muuda_kaup')
          AND p.prosqlbody IS NOT NULL AND l.lanname='sql' AND p.provolatile='v'
          AND p.prosecdef AND NOT p.proisstrict
          AND p.proconfig @> ARRAY['search_path=public, pg_temp']
          AND obj_description(p.oid,'pg_proc') IS NOT NULL)<>2 THEN
        RAISE EXCEPTION 'Telefoni funktsioonide omadused ei vasta nõuetele';
    END IF;
    BEGIN
        SELECT i.e_meil,t.tootaja_id INTO v_e_meil,v_muutja
        FROM tootaja AS t INNER JOIN isik AS i USING (isik_id)
        INNER JOIN tootaja_rolli_omamine AS o USING (tootaja_id)
        INNER JOIN tootaja_roll AS r USING (tootaja_roll_id)
        WHERE r.kood='KAUBAHALDUR' AND o.lopu_aeg='infinity'
        ORDER BY t.tootaja_id FETCH FIRST 1 ROW ONLY;
        v_oige_e_meil:=v_e_meil;
        SELECT k.kaup_id,to_jsonb(k) INTO v_id,v_algne FROM kaup AS k WHERE kauba_kood='APL001';
        SELECT xmin::text INTO v_ver FROM v_kaubad_muutmiseks WHERE kauba_kood='APL001';
        v_vana_ver:=v_ver;
        SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'APL001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'UPD001' OR NOT EXISTS (
            SELECT 1 FROM kaup AS k INNER JOIN nutitelefon AS n USING (kaup_id)
            INNER JOIN kaamera AS e ON e.kaamera_id=n.eesmine_kaamera_id
            INNER JOIN kaamera AS t ON t.kaamera_id=n.tagumine_kaamera_id
            INNER JOIN sisemalu AS m USING (sisemalu_id)
            WHERE k.kaup_id=v_id AND k.kauba_kood='UPD001' AND k.nimetus=v_nimetus
                AND k.hind=v_hind AND k.pildi_aadress IS NULL AND k.viimase_muutja_id=v_muutja
                AND e.kood=12.0 AND t.kood=48.0 AND m.kood=256
                AND to_jsonb(k)->'reg_aeg'=v_algne->'reg_aeg'
                AND to_jsonb(k)->'registreerija_id'=v_algne->'registreerija_id'
                AND to_jsonb(k)->'kauba_seisundi_liik_id'=v_algne->'kauba_seisundi_liik_id'
                AND k.viimase_muutm_aeg=CURRENT_TIMESTAMP::timestamptz(0)) THEN
            RAISE EXCEPTION 'OP6 ei muutnud mõlemat rida või muutis säilitatavaid välju';
        END IF;
        SELECT to_jsonb(k) INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT to_jsonb(n) INTO v_telefon FROM nutitelefon AS n WHERE kaup_id=v_id;
        v_nimetus:='Vananenud muudatus';
        SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id)
            OR v_telefon IS DISTINCT FROM (SELECT to_jsonb(n) FROM nutitelefon AS n WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP6 kirjutas vananenud xmin versiooni üle';
        END IF;
        SELECT xmin::text INTO v_ver FROM v_kaubad_muutmiseks WHERE kauba_kood='UPD001';
        IF v_ver=v_vana_ver THEN RAISE EXCEPTION 'Versioonikatse ei tekitanud uut tehinguversiooni'; END IF;
        v_nimetus:='Registreeritud kontrolltelefon';
        SELECT f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'REG001' OR NOT EXISTS (
            SELECT 1 FROM kaup AS k INNER JOIN nutitelefon AS n USING (kaup_id)
            INNER JOIN kauba_seisundi_liik AS s USING (kauba_seisundi_liik_id)
            INNER JOIN kaamera AS e ON e.kaamera_id=n.eesmine_kaamera_id
            INNER JOIN kaamera AS t ON t.kaamera_id=n.tagumine_kaamera_id
            WHERE k.kauba_kood='REG001' AND s.kood=1 AND k.registreerija_id=v_muutja
                AND k.viimase_muutja_id=v_muutja AND k.pildi_aadress IS NULL
                AND e.kood=12.0 AND t.kood=48.0) THEN
            RAISE EXCEPTION 'OP1 ei loonud õiget kauba ja telefoni paari';
        END IF;
        SELECT f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR (SELECT count(*) FROM kaup WHERE kauba_kood='REG001')<>1 THEN
            RAISE EXCEPTION 'OP1 ei lükanud korduvat koodi muutuseta tagasi';
        END IF;
        v_kood:='REG002';
        v_e_meil:='puuduv@example.invalid';
        SELECT f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR EXISTS (SELECT 1 FROM kaup WHERE kauba_kood=v_kood) THEN
            RAISE EXCEPTION 'OP1 registreeris kauba puuduva töötajaga';
        END IF;
        SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP6 muutis kauba puuduva töötajaga';
        END IF;
        v_e_meil:=v_oige_e_meil;
        FOR v_tabel,v_kood_tekst IN SELECT a.tabel,a.kood FROM (VALUES
            ('brand','APPLE'),('kaamera','12.0'),('kaamera','48.0'),
            ('sisemalu','256'),('diagonaal','6.1'),('protsessor','A16'),
            ('ekraani_resolutsioon','2556x1179')
        ) AS a(tabel,kood)
        LOOP
            EXECUTE format('UPDATE public.%I SET on_aktiivne=FALSE WHERE kood::text=$1',v_tabel) USING v_kood_tekst;
            SELECT f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
            IF v_tulemus IS NOT NULL OR EXISTS (SELECT 1 FROM kaup WHERE kauba_kood=v_kood) THEN
                RAISE EXCEPTION 'OP1 kasutas mitteaktiivset klassifikaatorit %',v_tabel;
            END IF;
            SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
            IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id)
                OR v_telefon IS DISTINCT FROM (SELECT to_jsonb(n) FROM nutitelefon AS n WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION 'OP6 kasutas mitteaktiivset klassifikaatorit %',v_tabel;
            END IF;
            EXECUTE format('UPDATE public.%I SET on_aktiivne=TRUE WHERE kood::text=$1',v_tabel) USING v_kood_tekst;
        END LOOP;
        UPDATE kauba_seisundi_liik SET on_aktiivne=FALSE WHERE kood=1;
        BEGIN
            PERFORM f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179');
            RAISE EXCEPTION 'Suletud algseisund lubati';
        EXCEPTION WHEN check_violation THEN
            GET STACKED DIAGNOSTICS v_kitsendus=CONSTRAINT_NAME;
            IF v_kitsendus<>'kaup_aktiivne_seisund' THEN RAISE; END IF;
        END;
        v_tulemus:=NULL;
        IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION 'OP1 kasutas mitteaktiivset algseisundit'; END IF;
        UPDATE kauba_seisundi_liik SET on_aktiivne=TRUE WHERE kood=1;
        v_brand:='PUUDUV';
        SELECT f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION 'OP1 kasutas olematut brändi'; END IF;
        SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION 'OP6 kasutas olematut brändi'; END IF;
        v_brand:='APPLE';
        FOR v_seisund IN SELECT unnest(ARRAY[2,4]::smallint[])
        LOOP
            PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => v_seisund);
            SELECT xmin::text,to_jsonb(k) INTO v_ver,v_enne FROM kaup AS k WHERE kaup_id=v_id;
            BEGIN
                PERFORM f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => (v_hind+1)::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179');
                RAISE EXCEPTION 'OP6 lubas andmete muutmise';
            EXCEPTION WHEN check_violation THEN
                GET STACKED DIAGNOSTICS v_kitsendus=CONSTRAINT_NAME;
                IF v_kitsendus<>'kaup_muudetavus' THEN RAISE; END IF;
            END;
            v_tulemus:=NULL;
            IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION 'OP6 lubas keelatud seisundi %',v_seisund;
            END IF;
        END LOOP;
        PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => 3);
        SELECT xmin::text INTO v_ver FROM kaup WHERE kaup_id=v_id;
        -- Registreeritud kontrolltelefon on lõpetamata, seega muudetav kaup vajab teist nimetust.
        v_nimetus:='Mitteaktiivne kontrolltelefon';
        SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'UPD001' THEN RAISE EXCEPTION 'OP6 peab lubama seisundit 3'; END IF;
        SELECT xmin::text,to_jsonb(k) INTO v_ver,v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT to_jsonb(n) INTO v_telefon FROM nutitelefon AS n WHERE kaup_id=v_id;
        v_hind:=0;
        BEGIN
            SELECT f_registreeri_nutitelefon(
            p_kauba_kood => v_kood,
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
            RAISE EXCEPTION 'OP1 võttis vastu keelatud hinna';
        EXCEPTION WHEN check_violation THEN
            GET STACKED DIAGNOSTICS v_kitsendus=CONSTRAINT_NAME;
            IF v_kitsendus<>'ck_kaup_hind_positiivne' THEN RAISE; END IF;
        END;
        BEGIN
            SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
            RAISE EXCEPTION 'OP6 võttis vastu keelatud hinna';
        EXCEPTION WHEN check_violation THEN
            GET STACKED DIAGNOSTICS v_kitsendus=CONSTRAINT_NAME;
            IF v_kitsendus<>'ck_kaup_hind_positiivne' THEN RAISE; END IF;
        END;
        IF EXISTS (SELECT 1 FROM kaup WHERE kauba_kood='REG002')
            OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id)
            OR v_telefon IS DISTINCT FROM (SELECT to_jsonb(n) FROM nutitelefon AS n WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'Kitsenduse viga jättis osalise muudatuse';
        END IF;
        v_hind:=999;
        DELETE FROM nutitelefon WHERE kaup_id=v_id;
        SELECT f_muuda_kaup(
            p_ver => v_ver,
            p_kauba_kood_vana => 'UPD001',
            p_kauba_kood_uus => 'UPD001',
            p_nimetus => v_nimetus,
            p_hind => v_hind::numeric,
            p_kirjeldus => 'Funktsiooniga hallatava telefoni sisuline kontrollkirjeldus.',
            p_pildi_aadress => NULL::varchar,
            p_e_meil => v_e_meil,
            p_brandi_kood => v_brand,
            p_on_veekindel => TRUE,
            p_on_sormejalelugeja => FALSE,
            p_kaamera_kood_eesmine => 12.0::numeric,
            p_kaamera_kood_tagumine => 48.0::numeric,
            p_sisemalu_kood => 256::integer,
            p_diagonaali_kood => 6.1::numeric,
            p_protsessori_kood => 'A16',
            p_ekraani_resolutsiooni_kood => '2556x1179') INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP6 muutis telefoni kirjeta kaupa';
        END IF;
        RAISE EXCEPTION USING ERRCODE='ZT001',MESSAGE='Katsemuudatuste eemaldamine';
    EXCEPTION WHEN SQLSTATE 'ZT001' THEN NULL;
    END;
END;
$telefon$;

-- Kategooriate ja variantide tegelik muutus peab uuendama ka kauba rida.
DO $seosed$
DECLARE
    v_e_meil varchar;
    v_muutja integer;
    v_id integer;
    v_tulemus varchar;
    v_enne jsonb;
    v_seosed jsonb;
    v_nimi text;
    v_param text;
    v_kood text;
    v_seisund smallint;
    v_kategooriad text[];
BEGIN
    IF (SELECT count(*) FROM pg_proc AS p INNER JOIN pg_namespace AS n ON n.oid=p.pronamespace
        INNER JOIN pg_language AS l ON l.oid=p.prolang
        WHERE n.nspname='public' AND p.proname IN ('f_leia_tootaja',
            'f_lisa_kaup_kategooriasse','f_eemalda_kaup_kategooriast',
            'f_lisa_kauba_variant','f_eemalda_kauba_variant')
          AND p.prosqlbody IS NOT NULL AND l.lanname='sql' AND p.provolatile='v'
          AND p.prosecdef AND NOT p.proisstrict
          AND p.proconfig @> ARRAY['search_path=public, pg_temp']
          AND obj_description(p.oid,'pg_proc') IS NOT NULL)<>5 THEN
        RAISE EXCEPTION 'Seoste funktsioonide või ühise otsingu omadused on puudulikud';
    END IF;
    BEGIN
        SELECT i.e_meil,t.tootaja_id INTO v_e_meil,v_muutja
        FROM tootaja AS t INNER JOIN isik AS i USING (isik_id)
        INNER JOIN tootaja_rolli_omamine AS o USING (tootaja_id)
        INNER JOIN tootaja_roll AS r USING (tootaja_roll_id)
        WHERE r.kood='KAUBAHALDUR' AND o.lopu_aeg='infinity'
        ORDER BY t.tootaja_id FETCH FIRST 1 ROW ONLY;
        IF (SELECT count(*) FROM f_leia_tootaja(p_e_meil => upper(v_e_meil),p_rolli_kood => 'KAUBAHALDUR'))<>1
            OR EXISTS (SELECT 1 FROM f_leia_tootaja(p_e_meil => 'puuduv@example.invalid',p_rolli_kood => 'KAUBAHALDUR')) THEN
            RAISE EXCEPTION 'Ühine töötajaotsing ei vasta e-posti unikaalsusele';
        END IF;
        SELECT kaup_id INTO v_id FROM kaup WHERE kauba_kood='APL001';
        UPDATE kauba_kategooria_tyyp SET on_aktiivne=FALSE
        WHERE kauba_kategooria_tyyp_id=(SELECT kauba_kategooria_tyyp_id
            FROM kauba_kategooria WHERE kood='MEESTELEFONID');
        SELECT f_lisa_kaup_kategooriasse(p_kauba_kood => 'APL001',
            p_kauba_kategooria_kood => 'MEESTELEFONID',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR EXISTS (SELECT 1 FROM kauba_kategooria_omamine
            JOIN kauba_kategooria USING (kauba_kategooria_id)
            WHERE kaup_id=v_id AND kood='MEESTELEFONID') THEN
            RAISE EXCEPTION 'OP7 lubas lisada suletud tüübiga kategooria';
        END IF;
        UPDATE kauba_kategooria_tyyp SET on_aktiivne=TRUE
        WHERE kauba_kategooria_tyyp_id=(SELECT kauba_kategooria_tyyp_id
            FROM kauba_kategooria WHERE kood='MEESTELEFONID');
        PERFORM pg_temp.u9_aeg(p_id => v_id);
        SELECT f_lisa_kaup_kategooriasse(p_kauba_kood => 'APL001',
            p_kauba_kategooria_kood => 'MEESTELEFONID',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR NOT EXISTS (
            SELECT 1 FROM kauba_kategooria_omamine AS o
            INNER JOIN kauba_kategooria AS c USING (kauba_kategooria_id)
            INNER JOIN kaup AS k USING (kaup_id)
            WHERE o.kaup_id=v_id AND c.kood='MEESTELEFONID'
                AND k.viimase_muutja_id=v_muutja AND k.viimase_muutm_aeg>k.reg_aeg) THEN
            RAISE EXCEPTION 'OP7 ei loonud seost ega uuendanud kauba muutjat ja aega';
        END IF;
        SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
        INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT f_lisa_kaup_kategooriasse(p_kauba_kood => 'APL001',
            p_kauba_kategooria_kood => 'MEESTELEFONID',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
            SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
            FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP7 korduv paar muutis kauba rida';
        END IF;
        UPDATE kauba_kategooria SET on_aktiivne=FALSE WHERE kood='MEESTELEFONID';
        PERFORM pg_temp.u9_aeg(p_id => v_id);
        SELECT f_eemalda_kaup_kategooriast(p_kauba_kood => 'APL001',
            p_kauba_kategooria_kood => 'MEESTELEFONID',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR EXISTS (
            SELECT 1 FROM kauba_kategooria_omamine AS o
            INNER JOIN kauba_kategooria AS c USING (kauba_kategooria_id)
            WHERE o.kaup_id=v_id AND c.kood='MEESTELEFONID')
            OR NOT EXISTS (SELECT 1 FROM kaup WHERE kaup_id=v_id
                AND viimase_muutja_id=v_muutja AND viimase_muutm_aeg>reg_aeg) THEN
            RAISE EXCEPTION 'OP8 ei eemaldanud ka mitteaktiivse kategooria seost';
        END IF;
        UPDATE kauba_kategooria SET on_aktiivne=TRUE WHERE kood='MEESTELEFONID';
        SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
        INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT f_eemalda_kaup_kategooriast(p_kauba_kood => 'APL001',
            p_kauba_kategooria_kood => 'MEESTELEFONID',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
            SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
            FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP8 puuduva seose korral muutis kauba rida';
        END IF;
        PERFORM pg_temp.u9_aeg(p_id => v_id);
        SELECT f_lisa_kauba_variant(p_kauba_kood => 'APL001',
            p_varv_kood => 'WHITE',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR NOT EXISTS (
            SELECT 1 FROM kauba_variant AS o INNER JOIN varv AS c USING (varv_id)
            INNER JOIN kaup AS k USING (kaup_id)
            WHERE o.kaup_id=v_id AND c.kood='WHITE'
                AND k.viimase_muutja_id=v_muutja AND k.viimase_muutm_aeg>k.reg_aeg) THEN
            RAISE EXCEPTION 'OP9 ei loonud varianti ega uuendanud kauba muutjat ja aega';
        END IF;
        SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
        INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT f_lisa_kauba_variant(p_kauba_kood => 'APL001',
            p_varv_kood => 'WHITE',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
            SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
            FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP9 korduv paar muutis kauba rida';
        END IF;
        UPDATE varv SET on_aktiivne=FALSE WHERE kood='WHITE';
        PERFORM pg_temp.u9_aeg(p_id => v_id);
        SELECT f_eemalda_kauba_variant(p_kauba_kood => 'APL001',
            p_varv_kood => 'WHITE',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS DISTINCT FROM 'APL001' OR EXISTS (
            SELECT 1 FROM kauba_variant AS o INNER JOIN varv AS c USING (varv_id)
            WHERE o.kaup_id=v_id AND c.kood='WHITE')
            OR NOT EXISTS (SELECT 1 FROM kaup WHERE kaup_id=v_id
                AND viimase_muutja_id=v_muutja AND viimase_muutm_aeg>reg_aeg) THEN
            RAISE EXCEPTION 'OP10 ei eemaldanud ka mitteaktiivse värvi varianti';
        END IF;
        UPDATE varv SET on_aktiivne=TRUE WHERE kood='WHITE';
        SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
        INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT f_eemalda_kauba_variant(p_kauba_kood => 'APL001',
            p_varv_kood => 'WHITE',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
            SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
            FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP10 puuduva variandi korral muutis kauba rida';
        END IF;

        FOR v_nimi,v_param,v_kood IN SELECT a.nimi,a.param,a.kood FROM (VALUES
            ('f_lisa_kaup_kategooriasse','p_kauba_kategooria_kood','MEESTELEFONID'),
            ('f_eemalda_kaup_kategooriast','p_kauba_kategooria_kood','NAISTELEFONID'),
            ('f_lisa_kauba_variant','p_varv_kood','WHITE'),
            ('f_eemalda_kauba_variant','p_varv_kood','BLACK')
        ) AS a(nimi,param,kood)
        LOOP
            SELECT jsonb_build_object('k',to_jsonb(k),'c',(
                SELECT jsonb_agg(to_jsonb(o) ORDER BY kauba_kategooria_id)
                FROM kauba_kategooria_omamine AS o WHERE kaup_id=v_id),'v',(
                SELECT jsonb_agg(to_jsonb(o) ORDER BY varv_id)
                FROM kauba_variant AS o WHERE kaup_id=v_id))
            INTO v_seosed FROM kaup AS k WHERE kaup_id=v_id;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,%I => $2,p_e_meil => $3)',v_nimi,v_param)
                INTO v_tulemus USING 'APL001',v_kood,'puuduv@example.invalid';
            IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION '% lubas puuduva töötaja',v_nimi; END IF;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,%I => $2,p_e_meil => $3)',v_nimi,v_param)
                INTO v_tulemus USING 'PUUDUV',v_kood,v_e_meil;
            IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION '% leidis olematu kauba',v_nimi; END IF;
            EXECUTE format('SELECT public.%I(p_kauba_kood => $1,%I => $2,p_e_meil => $3)',v_nimi,v_param)
                INTO v_tulemus USING 'APL001','PUUDUV',v_e_meil;
            IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION '% leidis olematu klassifikaatori',v_nimi; END IF;
            IF v_seosed IS DISTINCT FROM (
                SELECT jsonb_build_object('k',to_jsonb(k),'c',(
                    SELECT jsonb_agg(to_jsonb(o) ORDER BY kauba_kategooria_id)
                    FROM kauba_kategooria_omamine AS o WHERE kaup_id=v_id),'v',(
                    SELECT jsonb_agg(to_jsonb(o) ORDER BY varv_id)
                    FROM kauba_variant AS o WHERE kaup_id=v_id)) FROM kaup AS k WHERE kaup_id=v_id) THEN
                RAISE EXCEPTION '% muutis puuduvate eeltingimustega andmeid',v_nimi;
            END IF;
            FOR v_seisund IN SELECT unnest(ARRAY[2,4]::smallint[])
            LOOP
                PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => v_seisund);
                SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
                INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
                PERFORM pg_temp.u9_viga(p_lause => format('SELECT public.%I(p_kauba_kood => %L,%I => %L,p_e_meil => %L)',
                    v_nimi,'APL001',v_param,v_kood,v_e_meil),
                    p_reegel => CASE WHEN v_param='p_varv_kood' THEN 'kauba_variant_kauba_muudetavus'
                        ELSE 'kauba_kategooria_omamine_kauba_muudetavus' END);
                v_tulemus:=NULL;
                IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
                    SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
                    FROM kaup AS k WHERE kaup_id=v_id) THEN
                    RAISE EXCEPTION '% lubas keelatud seisundi %',v_nimi,v_seisund;
                END IF;
            END LOOP;
            PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => 1);
        END LOOP;
        UPDATE kauba_kategooria SET on_aktiivne=FALSE WHERE kood='MEESTELEFONID';
        SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
        INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        SELECT f_lisa_kaup_kategooriasse(p_kauba_kood => 'APL001',
            p_kauba_kategooria_kood => 'MEESTELEFONID',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL THEN RAISE EXCEPTION 'OP7 kasutas mitteaktiivset kategooriat'; END IF;
        SELECT f_lisa_kauba_variant(p_kauba_kood => 'APL001',
            p_varv_kood => 'BLUE',p_e_meil => v_e_meil) INTO v_tulemus;
        IF v_tulemus IS NOT NULL OR v_enne IS DISTINCT FROM (
            SELECT to_jsonb(k)||jsonb_build_object('xmin',k.xmin::text,'cmin',k.cmin::text)
            FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'Mitteaktiivse klassifikaatori lisamine muutis kauba rida';
        END IF;
        SELECT array_agg(c.kood::text ORDER BY c.kood) INTO v_kategooriad
        FROM kauba_kategooria_omamine AS o
        INNER JOIN kauba_kategooria AS c USING (kauba_kategooria_id) WHERE o.kaup_id=v_id;
        FOREACH v_kood IN ARRAY v_kategooriad
        LOOP
            SELECT f_eemalda_kaup_kategooriast(p_kauba_kood => 'APL001',
                p_kauba_kategooria_kood => v_kood,p_e_meil => v_e_meil) INTO v_tulemus;
            IF v_tulemus IS DISTINCT FROM 'APL001' THEN RAISE EXCEPTION 'OP8 ei eemaldanud viimast kategooriat'; END IF;
        END LOOP;
        SELECT to_jsonb(k) INTO v_enne FROM kaup AS k WHERE kaup_id=v_id;
        PERFORM pg_temp.u9_viga(p_lause => format('SELECT f_aktiveeri_kaup(p_kauba_kood => %L,p_e_meil => %L)','APL001',v_e_meil),p_reegel => 'kaup_aktiveerimine');
        v_tulemus:=NULL;
        IF v_tulemus IS NOT NULL OR EXISTS (SELECT 1 FROM kauba_kategooria_omamine WHERE kaup_id=v_id)
            OR v_enne IS DISTINCT FROM (SELECT to_jsonb(k) FROM kaup AS k WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'Viimase kategooria eemaldamine rikkus aktiveerimise eeltingimust';
        END IF;
        RAISE EXCEPTION USING ERRCODE='ZT001',MESSAGE='Katsemuudatuste eemaldamine';
    EXCEPTION WHEN SQLSTATE 'ZT001' THEN NULL;
    END;
END;
$seosed$;

-- Töötaja rolli, töösuhte seisundi, rolli kehtivuse ja isiku seisundi kontroll.
DO $volitus$
DECLARE
    v_e_meil varchar;
    v_muutja integer;
    v_juhataja varchar;
    v_id integer;
    v_tulemus varchar;
    v_lause text;
    v_lubatud boolean;
BEGIN
    BEGIN
        SELECT i.e_meil,t.tootaja_id INTO v_e_meil,v_muutja
        FROM tootaja AS t INNER JOIN isik AS i USING (isik_id)
        INNER JOIN tootaja_rolli_omamine AS o USING (tootaja_id)
        INNER JOIN tootaja_roll AS r USING (tootaja_roll_id)
        WHERE r.kood='KAUBAHALDUR' AND o.lopu_aeg='infinity'
        ORDER BY t.tootaja_id FETCH FIRST 1 ROW ONLY;
        SELECT i.e_meil INTO v_juhataja
        FROM tootaja AS t INNER JOIN isik AS i USING (isik_id)
        INNER JOIN tootaja_rolli_omamine AS o USING (tootaja_id)
        INNER JOIN tootaja_roll AS r USING (tootaja_roll_id)
        WHERE r.kood='JUHATAJA' AND o.lopu_aeg='infinity'
        ORDER BY t.tootaja_id FETCH FIRST 1 ROW ONLY;
        SELECT kaup_id INTO v_id FROM kaup WHERE kauba_kood='APL001';
        IF v_e_meil IS NULL OR v_juhataja IS NULL OR lower(v_e_meil)=lower(v_juhataja) THEN
            RAISE EXCEPTION 'Kontroll vajab eraldi kauba haldurit ja juhatajat';
        END IF;
        IF EXISTS (SELECT 1 FROM f_leia_tootaja(p_e_meil => v_e_meil,p_rolli_kood => 'JUHATAJA'))
            OR EXISTS (SELECT 1 FROM f_leia_tootaja(p_e_meil => v_juhataja,p_rolli_kood => 'KAUBAHALDUR')) THEN
            RAISE EXCEPTION 'Töötajaotsing ei arvesta rolli';
        END IF;

        PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => 2);
        IF f_lopeta_kaup(p_kauba_kood => 'APL001',p_e_meil => v_e_meil) IS NOT NULL
            OR f_muuda_kaup_mitteaktiivseks(p_kauba_kood => 'APL001',p_e_meil => v_juhataja) IS NOT NULL
            OR NOT EXISTS (SELECT 1 FROM kaup AS k INNER JOIN kauba_seisundi_liik AS s
                USING (kauba_seisundi_liik_id) WHERE k.kaup_id=v_id AND s.kood=2) THEN
            RAISE EXCEPTION 'Kauba haldur lõpetas kauba või juhataja muutis selle mitteaktiivseks';
        END IF;
        PERFORM pg_temp.u9_seisund(p_id => v_id,p_kood => 1);
        IF f_unusta_kaup(p_kauba_kood => 'APL001',p_e_meil => v_juhataja) IS NOT NULL
            OR f_unusta_kaup(p_kauba_kood => 'APL001',p_e_meil => 'puuduv@example.invalid') IS NOT NULL
            OR NOT EXISTS (SELECT 1 FROM kaup WHERE kaup_id=v_id) THEN
            RAISE EXCEPTION 'OP2 kustutas kauba ilma kauba halduri volituseta';
        END IF;

        FOR v_lause,v_lubatud IN SELECT a.lause,a.lubatud FROM (VALUES
            ('UPDATE tootaja SET tootaja_seisundi_liik_id=(SELECT tootaja_seisundi_liik_id FROM tootaja_seisundi_liik WHERE kood=''KA'') WHERE tootaja_id=%s',TRUE),
            ('UPDATE tootaja SET tootaja_seisundi_liik_id=(SELECT tootaja_seisundi_liik_id FROM tootaja_seisundi_liik WHERE kood=''PU'') WHERE tootaja_id=%s',TRUE),
            ('UPDATE tootaja SET tootaja_seisundi_liik_id=(SELECT tootaja_seisundi_liik_id FROM tootaja_seisundi_liik WHERE kood=''PE'') WHERE tootaja_id=%s',FALSE),
            ('UPDATE tootaja SET tootaja_seisundi_liik_id=(SELECT tootaja_seisundi_liik_id FROM tootaja_seisundi_liik WHERE kood=''LO'') WHERE tootaja_id=%s',FALSE),
            ('UPDATE tootaja_rolli_omamine SET lopu_aeg=CURRENT_TIMESTAMP-INTERVAL ''1 minute'' WHERE tootaja_id=%s AND lopu_aeg=''infinity''',FALSE),
            ('UPDATE tootaja_rolli_omamine SET alguse_aeg=CURRENT_TIMESTAMP+INTERVAL ''1 day'' WHERE tootaja_id=%s AND lopu_aeg=''infinity''',FALSE),
            ('UPDATE isik SET isiku_seisundi_liik_id=(SELECT isiku_seisundi_liik_id FROM isiku_seisundi_liik WHERE kood=''SU'') WHERE isik_id=(SELECT isik_id FROM tootaja WHERE tootaja_id=%s)',FALSE)
        ) AS a(lause,lubatud)
        LOOP
            BEGIN
                EXECUTE format(v_lause,v_muutja);
                SELECT f_aktiveeri_kaup(p_kauba_kood => 'APL001',p_e_meil => v_e_meil) INTO v_tulemus;
                IF (v_tulemus IS NOT DISTINCT FROM 'APL001')<>v_lubatud THEN
                    RAISE EXCEPTION 'Volituse kontroll ei vastanud olukorrale: %',v_lause;
                END IF;
                RAISE EXCEPTION USING ERRCODE='ZT002',MESSAGE='Olukorra eemaldamine';
            EXCEPTION WHEN SQLSTATE 'ZT002' THEN NULL;
            END;
        END LOOP;
        RAISE EXCEPTION USING ERRCODE='ZT001',MESSAGE='Katsemuudatuste eemaldamine';
    EXCEPTION WHEN SQLSTATE 'ZT001' THEN NULL;
    END;
END;
$volitus$;

ROLLBACK;
