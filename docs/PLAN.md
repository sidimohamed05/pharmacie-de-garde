# Dawaï — Plan d'exécution approuvé

> À lire au début de chaque session (avec `CLAUDE.md`).
> Règle : une étape à la fois → dire comment tester → s'arrêter → commit **uniquement** après accord de l'utilisateur.
> Légende : ✅ terminé · ⏳ en cours / bloqué sur une action de l'utilisateur · ⬜ à faire

Lien public : https://dawai-mr.vercel.app · Dépôt : https://github.com/sidimohamed05/pharmacie-de-garde · Projet Supabase : `rrvszizvxxmqemrpjgid`

## Modifications du plan validées par l'utilisateur
- 0.1 + 0.2 fusionnées (init + Vite + Tailwind) ; 0.3 + 0.4 fusionnées (tokens + i18n/RTL).
- Le test Human (détection, N, clignement) a été avancé juste après la phase 0.
- Le repli par PIN du propriétaire (après 3 échecs) est déplacé en **phase 4**.
- `resolve-maps-link` : déploiement sans installation globale (tableau de bord Supabase, `npx`, ou MCP `deploy_edge_function`).
- Le SQL devait être appliqué par Claude via le **MCP Supabase**. **Depuis le 2026-12-09, le MCP ne se connecte plus dans VS Code** : chaque migration est écrite dans `supabase/migrations/` et **collée à la main** par l'utilisateur dans le SQL Editor, suivie d'un fichier de test `supabase/tests/NNN_*_test.sql` qui renvoie un tableau (test, نجح/فشل, détail) et annule tout.

---

## Phase 0 — Fondations
| # | Étape | État | Commit |
|---|---|---|---|
| 0.1 | `git init`, `.gitignore` (`.env*` sauf `.env.example`), `.env.example`, Vite (React + TS), Tailwind 4 | ✅ | `40eb3d3` |
| 0.2 | Tokens de design (`@theme static`), polices IBM Plex locales (@fontsource), i18n ar/fr/en + RTL, composants de nombres | ✅ | `c6b5929` |
| 0.3 | Labo visage `/dev/face` (Human, modèles locaux, clignement, défi de vivacité, références multiples, voix) | ✅ | `eaae9b8` |
| 0.4 | Client Supabase + `/dev/supabase` + écran d'erreur de config + `vercel.json` (SPA) + voix arabes | ✅ | `3b25af6` |
| 0.5 | GitHub (push) + déploiement Vercel, Site URL / Redirect URLs réglées dans Supabase | ✅ | — |
| 0.6 | MCP Supabase (`.mcp.json`, portée projet, OAuth) — testé : `list_tables` sur `public` vide | ✅ | `51906ed` |

## Phase 1 — Base
| # | Étape | État |
|---|---|---|
| 1.1 | `supabase/migrations/001_core.sql` : 9 tables (sans `face_embeddings`), RLS partout, `private.is_member` / `private.is_owner`, trigger profil, `join_code` `PH-XXXX`, triggers → `pharmacy_status` / `availability`, Realtime. Appliqué via MCP (`001_core` + `001_core_grants`), test comportemental OK (annulé), advisor sécurité : 0 alerte | ✅ |
| 1.2 | Structure react-router 8 + en-tête ; écran de choix « Citoyen / Pharmacien » (`src/lib/role.ts`), compteur live « X pharmacies ouvertes » (Realtime) | ✅ |
| 1.3 | Comptes pharmaciens : connexion, inscription, « vérifiez votre e-mail », mot de passe oublié / nouveau, `/pro` protégé | ✅ |
| 1.4 | `002_pharmacy_rpc.sql` : RPC `create_pharmacy`, `join_pharmacy(code)` (pending), `approve_member`, `reject_member`, `add_worker_by_email`, `get_join_code` + écrans `/pro` (créer, rejoindre, attente mise à jour en direct, membres, ajout par e-mail exact). SQL collé à la main dans le SQL Editor (refus MCP), test RPC de 38 cas OK (annulé) | ✅ |
| 1.5 | Edge Function `resolve-maps-link` (déployée via MCP, testée avec 2 vrais liens) + mini-carte « Est-ce bien votre pharmacie ? » | ✅ |
| 1.6 | `003_inventory` : catalogue initial (32 médicaments, sans code-barres), RPC `set_stock` / `adjust_stock` / `remove_from_stock` / `add_medicine` ; onglets propriétaire (Stock, Équipe, Présences, Réglages) ; employé en lecture seule ; trigger → `availability` vérifié (test 25 cas, `supabase/tests/003_inventory_test.sql`) | ✅ |
| 1.7 | `/citizen` : carte plein écran (OSM filtré), recherche de médicament avec suggestions, filtres « Ouvertes maintenant » / « De garde ce soir » / « Près de moi », bottom sheet mobile / liste latérale ordinateur, cartes avec WhatsApp / appel / itinéraire, Realtime `pharmacy_status` + `availability` ; page `/p/:id` (détails, statut en direct, médicaments disponibles + recherche). Pas de migration nécessaire | ✅ |
| 1.8 | `008_demo_seed` : colonne `is_demo` (badge « Démo » discret), 6 pharmacies de démo (Tevragh Zeina, Ksar, Teyarett, Dar Naïm, Sebkha, Arafat ; 3 ouvertes, 2 de garde ; stock riche / moyen / faible), sans membres ni téléphone, propriétaire technique sans connexion ; jamais Omiz ni Tanganil (réservés à Pharmacie Paris) ; test `supabase/tests/008_demo_seed_test.sql` | ✅ appliqué, fonctionne |
| 1.9 | Import du stock depuis un fichier (propriétaire, onglet Stock) : `.xlsx` (`read-excel-file` 9.3.25) ou `.csv` (`papaparse` 5.7.1), lu dans le navigateur ; modèle `.xlsx` à télécharger (généré avec `fflate`) ; aperçu ligne par ligne (dans le catalogue / nouveau / erreur + raison) ; mode « remplacer » ou « ajouter » ; `009_bulk_import` : RPC `bulk_import_stock` (tout ou rien, propriétaire) ; test `supabase/tests/009_bulk_import_test.sql` | ✅ testé dans l'interface (fichier de test SQL non exécuté) |

## Phase 2 — Effet waouh 1 : pointage visage + GPS
| # | Étape | État |
|---|---|---|
| 2.1 | Test Human (détection, N, clignement, seuil) | ✅ (fait en 0.3) |
| 2.2 | `004_face` : pgvector, `private.face_embeddings` `vector(1024)` (schéma privé, aucune lecture client), `enroll_face` (consentement obligatoire, 1–10 références, remplace les anciennes), `my_face_status`, `delete_my_face` ; écran `/pro/face` (consentement, défi look/right/left + clignement, une référence par pose) | ✅ testé sur téléphone (enregistrement, arrivée, départ, temps réel citoyen) |
| 2.3 | `check_in` / `check_out` (distance côté serveur, rayon ou `demo_mode`, comparaison 1:1 meilleure similarité cosinus ≥ 0,65 constante SQL, codes de résultat) + carte « Présence » dans `/pro` + page `/pro/clock` (position → 1 défi → empreinte frontale) + onglet Réglages (`set_pharmacy_settings`) | ✅ testé sur téléphone (enregistrement, arrivée, départ, temps réel citoyen) |
| 2.4 | Trigger → `pharmacy_status` + Realtime côté citoyen (« Ouverte maintenant » en direct) | ✅ |

## Phase 3 — Effet waouh 2 : code-barres
| # | Étape | État |
|---|---|---|
| 3.1 | Page `/pro/sell` (membres) : scanner `@zxing/browser` 0.2.1 (caméra arrière ; EAN/UPC, Code 128, GS1 DataMatrix → GTIN), saisie manuelle, vibration + bip ; bouton « Vendre » dans `/pro` ; le propriétaire associe un code inconnu à un médicament du catalogue (`link_barcode`) | ✅ testé sur téléphone |
| 3.2 | `006_sell` : `sell_medicine(pharmacy, barcode, quantité)` (membres, atomique, jamais < 0) + `link_barcode` (propriétaire) → trigger → `availability` « Indisponible » en direct ; test `supabase/tests/006_sell_test.sql` | ✅ collé, testé (SQL + téléphone : « Indisponible » en direct) |
| 3.3 | Vente sans code-barres : dans `/pro/sell`, choix « Scanner » / « Chercher par nom » (stock de la pharmacie uniquement, nom commercial ou DCI, sans casse ni accents) → même écran de vente ; « Code-barres non associé » propose aussi « Chercher par nom et vendre » (employé et propriétaire). `010_sell_by_medicine` : `sell_medicine(pharmacy, barcode default null, quantité default 1, medicine_id default null)`, exactement l'un des deux (`invalid_input`), anciens appels inchangés ; test `supabase/tests/010_sell_by_medicine_test.sql` | ✅ testé dans l'interface (fichier de test SQL non exécuté) |

## Phase 4 — Ensuite
| # | Étape | État |
|---|---|---|
| 4.1 | Planning / gardes (`work_schedule`, `is_garde`) | ⬜ |
| 4.2 | Onglet « Présences » du propriétaire : jour par jour (flèches + date), arrivée / départ ou « encore à la pharmacie », méthode, distance ; Realtime (`007_attendance_realtime`) | ✅ (007 à coller) |
| 4.3 | Réglages : rayon de pointage et `demo_mode` (`set_pharmacy_settings`, 004) + modification des informations de la pharmacie (nom, moughataa, adresse, téléphone, WhatsApp, lien de localisation avec mini-carte de confirmation). `012_update_pharmacy` : RPC `update_pharmacy` (propriétaire, mêmes règles que `create_pharmacy`) ; `UPDATE` direct sur `pharmacies` retiré aux clients ; test `supabase/tests/012_update_pharmacy_test.sql` | ✅ testé dans l'interface (fichier de test SQL non exécuté) |
| 4.4 | Repli PIN du propriétaire après 3 échecs de pointage | ⬜ |
| 4.5 | Traductions FR/EN complètes + voix FR/EN + finitions mobile | ⬜ |
| 4.6 | Pages `/dev/*` : routes uniquement en `npm run dev` (absentes du build de production) | ✅ |
| 4.7 | Haut de `/pro` : 3 tuiles en direct sur une ligne (pharmacie ouverte / fermée ; personnes présentes ; stock faible ou épuisé, propriétaire seulement → onglet Stock filtré `?filter=low`, ou `out` s'il n'y a que des épuisés), puis « Pointer » et « Vendre » côte à côte, puis les onglets. `011_present_count` : RPC `present_count(pharmacy)` (membres actifs, renvoie un nombre seulement) ; test `supabase/tests/011_present_count_test.sql` | ⚠️ 011 jamais collée dans Supabase → remplacée par `016_present_count` (v2.5c) |

---

## v2 (branche `v2`) — refonte web + Flutter
Décisions : réservation, lecture d'ordonnance, assistant, notifications et prix = plus tard, chacun dans une étape à part avec migration. Disponibilité en 3 niveaux sans nombre (`available` / `low` ≤ 3 / `out`), calculée côté serveur. Statuts aux couleurs des maquettes. Logo `logo-mark.svg`. Pages pharmacien : même système en attendant leurs maquettes.

| # | Étape | État |
|---|---|---|
| v2.0 | Structure `web/` `mobile/` `design/` `supabase/` ; Vercel Root Directory = `web` ; règle couche de données `web/src/data/` ; `design/` ajouté | ✅ |
| v2.1 | Système de design en code (sans toucher aux écrans) : tokens v2 dans `@theme` (`index.css`, noms nouveaux, v1 intact), Cairo 800 (`@fontsource/cairo` 5.3.1) + IBM Plex Sans Arabic ; `web/src/components/ui/` : `Button` (primary / dark / soft / ghost / danger, md 44 px / lg 56 px, loading, disabled), `Card` (selected, elevated), `Chip` (36 px + zone de toucher 44 px) + `Tag`, `IconButton` 44 px (soft / neutral / surface / dark / onDark, point lime), `StatusBadge` (available / low / out / open / closed ; pill ou inline), `HeroHeader` (+ `HeroBrand`, `HeroAccent`), `BottomNav` (4 éléments + bouton central), `BottomSheet` (`<dialog>` natif) + `SheetSurface` ; vitrine `/dev/ui` | ✅ (+ `ChipRow` : défilement horizontal seul, sans barre ; nombres : point décimal en ar/en, virgule en fr seulement) |
| v2.2 | Accueil citoyen v2 sur `/citizen` (ancien écran sur `/citizen-old` temporairement) : `HeroHeader` + carte de recherche flottante (suggestions du catalogue ; bouton code-barres → feuille avec scanner `@zxing` chargé à la demande + saisie manuelle → `findMedicineByBarcode`) ; 4 raccourcis (« Ouvertes » → `/citizen-old?open=1`, « Carte » → `/citizen-old`, « Réservations » et « Assistant » = « Bientôt », non cliquables) ; « Ouvertes près de vous » : 5 pharmacies ouvertes les plus proches (Realtime), sans position → par nom + bouton « Activer la position » ; `BottomNav` (Accueil, Carte ; Réservations / Compte « Bientôt » ; bouton central → message « Bientôt ») ; langue + changer de rôle dans une feuille (bouton du header) ; ancien bandeau masqué sur `/citizen`. Couche de données : `web/src/data/` (`getPharmacies`, `getPharmacyStatuses`, `subscribePharmacyStatuses`, `getMedicineCatalog`, `findMedicineByBarcode`, `DataError`), hooks dans `web/src/hooks/`. Choisir un médicament ouvre pour l'instant `/citizen-old?m=…` (écran résultat v2 à venir) | ✅ testé sur téléphone |
| v2.3 | `013_medicine_availability` : colonne `availability.level` (`available` > 3 / `low` 1–3 / `out` 0, `private.stock_level`), trigger 001 mis à jour, RPC publique `get_medicine_availability(medicine)` (pharmacies ouvertes maintenant, niveau, `open_until` = fin du créneau en cours dans `work_schedule`, jamais la quantité) ; test `supabase/tests/013_medicine_availability_test.sql`. Données : `getMedicineAvailability` / `subscribeMedicineAvailability`, `getMedicine`, `getPharmacy`, `getPharmacyStatus` / `subscribePharmacyStatus`, `getPharmacyMedicines` / `subscribePharmacyMedicines` ; hook générique `useLiveQuery` (rechargement groupé 300 ms). Écran `/m/:medicineId` (en-tête, compteur, carte « Carte » → `/citizen-old?m=`, la plus proche en premier avec cadre teal + « La plus proche », niveau, « ouverte jusqu'à » si planning, barre du bas appel + itinéraire, état vide, « M'alerter » = Bientôt). `/p/:id` refait en v2 (statut en direct, médicament cherché + niveau, WhatsApp / appel / itinéraire, infos, mini-carte, médicaments avec niveau). Accueil : recherche + code-barres → `/m/:id` ; « Ouvertes » et « Tout voir » déplient la liste sur place ; seul « Carte » mène encore à `/citizen-old` | ✅ (013 : 16/16 نجح) |
| v2.5 | Réservations. `014_reservations` : table `reservations` (code `DW-XXXX` sans caractères ambigus, quantité 1–3, nom, téléphone +222, note, statut pending / accepted / rejected / cancelled / collected, motif de refus, horodatages, `expires_at` = acceptation + 45 min), « expired » calculé à la lecture (vue `reservation_details` en `security_invoker`, et dans chaque RPC), RLS : le citoyen voit les siennes, les membres actifs celles de leur pharmacie ; écriture uniquement par RPC (`create_reservation`, `cancel_reservation`, `accept_reservation`, `reject_reservation`, `mark_reservation_collected` qui retire du stock comme `sell_medicine`) ; 2 réservations actives max par utilisateur ; refus si pharmacie fermée, démo, ou médicament `out` ; Realtime. Test `supabase/tests/014_reservations_test.sql`. Citoyen = connexion anonyme Supabase | ✅ (014 : 36/36 نجح) |
| v2.5b | `015_anonymous_guard` : `private.is_anonymous()` (claim JWT `is_anonymous`), seul contrôle. Les RPC pharmacien de 001–014 (lues dans la base, pas une liste écrite à la main ; SETOF / TABLE → `return query`) sont déplacées telles quelles dans `private` et remplacées dans `public` par une enveloppe de même signature qui appelle d'abord `private.assert_not_anonymous()` (`anonymous_not_allowed`) ; seules `create_reservation`, `cancel_reservation` et les lectures publiques restent ouvertes aux anonymes. Politiques RLS **restrictives** : rien sur profiles / members / schedule / attendance / inventory, aucune écriture sur pharmacies / medicines, ses propres réservations seulement. Réservation `pending` sans réponse = expirée 30 min après sa création (trigger `expires_at`, lecture « expired », plus comptée dans la limite, `accept` refuse). Test `supabase/tests/015_anonymous_guard_test.sql` (dont un contrôle qui liste toute fonction publique non protégée) | ✅ (015 appliquée, test نجح sauf `present_count` absente → 016 ; connexion anonyme réactivée) |
| v2.5c | `016_present_count` : 011 n'avait jamais été collée (la tuile « présents » de `/pro` échouait sans bruit) → `present_count` créée directement avec `assert_not_anonymous` (015 ne sera pas rejouée) ; ne **pas** coller 011. Test `supabase/tests/016_present_count_test.sql` (dont le contrôle 015 « toute fonction publique protégée ») | ✅ (016 appliquée, test نجح ; la tuile affiche 0) |
| v2.5d | Interface réservations. Données `web/src/data/reservations.ts` (`createReservation` crée la session anonyme au besoin, `cancelReservation`, `getReservation` / `subscribeReservation`, `getMyReservations` / `subscribeMyReservations`, `getPharmacyReservations` / `subscribePharmacyReservations`, `accept` / `reject` / `markReservationCollected` ; erreurs serveur → `DataError.code`). Citoyen : bouton lime « احجز » sur `/m/:id` (chaque pharmacie) et `/p/:id` (médicament cherché + liste), seulement si ouverte et non démo → feuille (nom, téléphone +222, 1–3 boîtes, note ; nom/téléphone mémorisés) → `/r/:id` suivi en direct (maquette Tracking : code, minutes restantes, étapes, pharmacie, itinéraire, annulation ; son + vibration à l'acceptation ; expiration recalculée localement) ; « حجوزاتي » `/r` (accueil + barre du bas). Pharmacien : onglet « الطلبات » (propriétaire et employé) avec compteur, bannière + son (WebAudio, activé au premier toucher) + `(n)` dans le titre à chaque nouvelle demande ; accepter, refuser avec motif (4 motifs + autre), remettre par code `DW-XXXX` ou depuis la liste (retire du stock) ; historique 24 h. Session anonyme ignorée par `/pro` et les pages de connexion | ⏳ à tester |
| v2.5e | Pointage visage « لم نتعرّف على وجهك » sur l'ordinateur. Ce message = code `face_mismatch` uniquement, produit par la comparaison de l'original après calcul de similarité → l'enveloppe 015 transmet bien les arguments. Modèles Human et `face.ts` inchangés. Hypothèse : enrôlement sur téléphone, pointage depuis la webcam du portable (similarité < 0,65). Test `supabase/tests/015_clock_wrappers_test.sql` : signatures enveloppe = original pour toutes les RPC enveloppées, arguments nommés de `check_in` / `check_out`, puis parcours complet avec un compte pharmacien (location_required, too_far, invalid_embedding, face_mismatch, ok, already_checked_in, check_out, not_checked_in, démo, not_member, anonymous_not_allowed) et égalité avec l'original. Pas de 017 sauf si ce test échoue | ⏳ test à coller |
| v2.6 | Côté pharmacien entièrement en v2. Couche de données complétée (`data/auth.ts`, `pharmacy.ts`, `stock.ts`, `presence.ts`) : plus aucun écran pharmacien n'importe Supabase (reste côté citoyen : `citizen/data.ts`, `lib/useOpenCount.ts`). Connexion / inscription / mot de passe oublié selon ProLogin (pas de « الدخول بالوجه » : non supporté). `ProShell` : barre latérale navy sur ordinateur, barre du bas sur téléphone (accueil, demandes avec compteur, pointage au centre, stock, équipe / compte), alerte des demandes partagée. `/pro` selon ProHome : statut + arriver/partir dans l'en-tête, carte lime de la plus ancienne demande, présents + stock faible (« ventes du jour » retirée : aucune donnée de ventes), raccourcis vendre / stock, colonne demandes sur ordinateur. Sections en pages : `/pro/requests`, `/pro/stock`, `/pro/team`, `/pro/attendance`, `/pro/settings` (compte, visage, langue, déconnexion) ; anciens `?tab=` redirigés | ⏳ à tester |
| v2.6b | Demandes : bout en bout validé par l'utilisateur (acceptation, `/r/:id` en direct). Correction : la liste partagée (`useReservationRequests` dans `ProShell`) ne dépend plus du seul Realtime → `act()` recharge après chaque action, rechargement à la (re)connexion du canal, au retour sur la page / en ligne, et toutes les 20 s ; réponses en retard ignorées ; `not_pending` & co → liste rechargée + message neutre. Compte à rebours `ExpiryCountdown` (mm:ss, rouge + icône sous 10 min). Corrigé aussi : premier clic perdu (l'indication du son disparaissait sous le doigt), titres navy sur en-tête navy (`ProPage` sans chevauchement). Vérifié dans Chromium avec un faux backend sans Realtime | ⏳ à tester |
| v2.7 | Nettoyage final. `/map` (maquettes Map / MapNight) : épingles (plus proche lime pulsante, ouvertes teal, fermées grises), recherche pharmacie + médicament, « ouvertes · N » / « toutes » (`?all=1`), feuille glissante (panneau latéral sur ordinateur), `?m=` = pharmacies qui ont le médicament (`getMedicineStockLevels`), nuit automatique (appareil sombre ou après le coucher du soleil, `lib/sun.ts`) + bouton (choix gardé jusqu'au prochain changement automatique). Tuiles : `lib/map-style.ts` seul ; MapTiler avec `VITE_MAPTILER_KEY`, sinon OSM recoloré ; clé refusée détectée par une requête de contrôle (MapTiler répond 403 **avec une image**) → OSM. Tuiles demandées en CORS (la restriction de domaine lit l'en-tête `Origin`). `/` = accueil citoyen, choix du rôle supprimé, « أنا صيدلي » ; `/citizen`, `/welcome`, `/citizen-old` redirigés. 404 / erreur / configuration en v2, favicon et titre. Écran v1, ancien en-tête, tokens v1 supprimés ; plus d'accès Supabase hors `web/src/data/` (sauf `/dev/supabase`). Non vérifié : rendu des styles MapTiler (pas de clé) | ⏳ à tester |
| v2.8 | `017_face_devices` (appliquée, test 28/28 نجح) : références du visage par appareil (3 max), `enroll_face` + `p_device_id` / `p_device_kind`, `my_face_status` liste les appareils, `delete_my_face_device` ; références d'avant 017 conservées ; seuil 0,65 inchangé. Interface `/pro/face` : liste des appareils (type, date, « cet appareil »), ajout, suppression un par un, limite ; `/pro/clock` propose d'ajouter l'appareil si le visage n'est pas reconnu ; bandeau d'alerte quand un visage est enregistré depuis un autre appareil (`web/src/pro/faceDevice.ts`). Limite : l'alerte n'apparaît que dans l'app, sur un navigateur qui a déjà ouvert l'espace pharmacien ; aucun e-mail ni notification | ⏳ à tester (téléphone + ordinateur) |
| v2.8a | Import intelligent **sans IA** (`/pro/stock/import`, propriétaire). Fichier lu dans le navigateur, jamais envoyé : Excel, CSV (`;` `,` tab, UTF-8 / 1252 / 1256), Word (tableaux). Code dans `web/src/pro/import/` : `extract/` (un lecteur par type de fichier) → `analyze.ts` (ligne de titres, colonnes par titre fr/ar/en puis par contenu) → `rows.ts` → serveur → `review.ts`. `018_smart_import` : `match_import_rows` (code-barres → nom nettoyé `private.med_key` → pg_trgm ; dosages contradictoires jamais proposés), `start_stock_import` + `import_stock_batch` (lots de 200, renvoi sans double effet), `last_stock_import` / `undo_stock_import` (7 jours, dernier import seulement, ventes faites depuis conservées), `get_import_layouts` / `save_import_layout`. Doublons additionnés ; codes internes (préfixe 2) ou sans clé valide ignorés ; CIP7 → CIP13. **Catalogue partagé protégé** : un médicament créé par un import **ou ajouté à la main** (`add_medicine`) est `verified = false` + `proposed_by`, visible des seules pharmacies qui l'ont apporté ou en stock (et des citoyens sur la page de cette pharmacie, jamais dans la recherche générale) jusqu'à `private.approve_medicine(...)` (SQL Editor) ; les codes-barres d'un fichier vont dans `pharmacy_barcodes` (propres à la pharmacie), jamais sur un médicament existant ; `pharmacy_catalog` / `find_pharmacy_medicine` pour l'écran stock et la vente. L'annulation supprime médicaments créés (si personne d'autre ne les utilise) et codes du fichier. Un code-barres lié par le propriétaire (`link_barcode`), même à un médicament vérifié, reste propre à sa pharmacie jusqu'à la révision. Voir « Panneau de révision ». L'ancien `bulk_import_stock` (009) reste tant que l'ancienne app est en ligne → à supprimer dans une migration suivante. Fichiers d'essai : `supabase/tests/fixtures/` (résultats attendus dans le README). Vérifié : SQL 80/80, navigateur 28/28 (import) et 8/8 (recherche citoyen) en local (PGlite) | ✅ 018 appliquée (test 80/80 et 015 21/21 نجح), poussé |
| v2.8b | Import par IA (Claude API) : texte libre, PDF, photos. Ajouter un `Extractor` dans `web/src/pro/import/extract/index.ts` qui appelle une Edge Function (clé API côté serveur uniquement) et renvoie des `Table` avec `columns` déjà remplies ; matching, révision et annulation inchangés. Attention : le fichier quittera l'appareil → le dire à l'écran et demander l'accord | ⬜ avant le lancement |
| 019 | `019_drop_old_import` (**appliquée** : 015 donne 67 lignes) : supprime l'ancien `bulk_import_stock` (009, public + private), qui créait des médicaments partagés. À coller **après** le push de v2.8a, une fois le déploiement Vercel « Ready » ; test 3 lignes | ⏳ après le push |
| tests | Tous les fichiers de `supabase/tests/` sont exécutables et passent avec 001–019 (vérifié en local, avant et après 019) : tableaux réécrits avec `array_append` (003, 004, 005, 006, 010, 011, 012), 006 aux règles de 018, 008 (ordre de tri), 014 et 015 (message de refus), 009 marqué « قديم، لا يُشغّل » (couvert par 018). Règle : une migration qui change une règle met à jour les anciens tests dans le même commit | ✅ |
| v2.9 | **Registre national des médicaments** (Ministère) = base du catalogue, une édition par an. Étapes : (1) `020_medicine_registry` + test ; (2) page `/admin/registry` ; (3) citoyen : recherche serveur `search_medicines`, prix officiel sur la fiche ; (4) import : boîte (« B/30 ») et registre d'abord (déjà dans 020, interface à vérifier avec les fixtures) ; (5) `docs/` mise à jour annuelle. **CSV mars 2026 régénéré** : `scripts/parse_registry.py` lit les cellules balisées du PDF (texte entier) ; l'ancien script, par positions, coupait des textes (nom, DCI ou forme de 273 lignes) et donnait 65 fois « Hors monopole » au lieu de « Monopole » ; il reste en secours (`parse_registry_positions.py`). Prix identiques. Résultat local : 2811 lignes = 2788 nouvelles, 10 de nos 32 médicaments fusionnés, 3 doublons, 10 à revoir (5 médicaments à deux prix) ; 22 de nos 32 restent, dont 11 avec suggestion. Clé = nom + DCI + forme nettoyés (`registry_key`) ; `medicines.id` ne change jamais. Après application : ne pas relancer 008 (il remplirait les pharmacies de démo avec tout le registre) | ⏳ 3/5 : 020 appliquée (49/49) ; /admin/registry validée par l'utilisateur ; **021 appliquée** (`021_manufacturer_key` : le fabricant fait partie de la clé ; 19/19, 020 49/49, 015 67/67, chiffres vérifiés en production) ; push de la page et de la recherche citoyen côté serveur (prix officiel, fabricant quand les noms sont identiques). Aperçu en production : 2794 nouveaux, 11 reconnus, 4 à vérifier (DAZEL KIT, STALIP E), 2 doublons, 33 hors répertoire. Ne pas « appliquer » avant que la recherche soit en ligne. Reste à faire : « Appliquer » (utilisateur) ; migration 022 : fabricant dans les réservations (vue `reservation_details`) ; 4/5 vérifier l'import avec le répertoire ; 5/5 documenter la mise à jour annuelle dans `docs/`. Ne pas relancer `008` après l'application |
| plus tard | **Panneau de révision « لوحة المراجعة »** (superviseur) : liste des médicaments non vérifiés (`verified = false`), fusion des doublons (stock, réservations, codes-barres), correction du nom, approbation. Aussi : codes-barres proposés par les pharmacies (`pharmacy_barcodes` d'un médicament sans code partagé ; le nombre de pharmacies d'accord aide à décider) → rendus partagés après révision. À construire avec le panneau du Ministère / du Syndicat. D'ici là : `private.approve_medicine(id, nom, forme, code-barres)` dans le SQL Editor. Tant qu'un médicament n'est pas approuvé, les citoyens ne le trouvent pas dans la recherche générale → approuver régulièrement | ⬜ |
| v2.10 | `022_reservation_manufacturer` : fabricant (`medicine_holder`) dans `reservation_details` ; demandes, accueil pharmacien, suivi. Test 8 lignes | ⏳ commit local ; coller 022 avant le push |
| v2.11 | Filtres `/map` + liste de l'accueil (`usePharmacyFilters.ts`, état dans l'URL) : moughataa, ouvertes, de garde aujourd'hui (masqué sans donnée ; aucune donnée « 24 h » en base) | ⏳ commit local |
| v2.12 | `023_subscriptions` : essai 90 j, codes d'activation (hachés, usage unique), badge « موثّقة », journal des superviseurs ; `/pro/subscription`, `/admin/subscriptions` ; réglages = une ligne de `private.subscription_settings`. Test 52 lignes ; ensuite 015 → 74, 016 → 8, 017 → 28. `payment-webhook` : structure seulement (501), non déployée | ⏳ commit local ; coller 023 avant le push |
| v2.13 | PWA : `manifest.webmanifest`, icônes (`public/icons`, depuis `design/logo-mark.svg`), `public/sw.js` + `offline.html`. Le service worker ne met en cache que des fichiers, **jamais** de données (depuis v2.19 : toute l'app, liste et version générées au build) | ⏳ commit local ; à tester sur téléphone |
| v2.14 | Retours du test téléphone (2026-12-20), 10 points, un commit chacun. **`024_mauritanian_phones`** : `private.mr_phone` (8 chiffres commençant par 2/3/4 ; +222, 00222, espaces, chiffres arabes → `+222XXXXXXXX`), utilisée par `create_pharmacy`, `update_pharmacy`, `create_reservation` ; triggers sur `pharmacies`, `reservations`, `subscription_settings` qui ne vérifient un numéro **que s'il change** (anciens numéros gardés ; la dernière requête de 024 les liste) ; test 19 lignes. **`025_stock_privacy`** : `availability` lisible par les seuls membres actifs (anon révoqué, politique publique de 023 supprimée → Realtime citoyen sur la table fermé), colonne `medicines.proposed_by` cachée, `search_medicines` ≤ 20 résultats ; nouvelles RPC publiques `get_pharmacy_medicine_level` (un médicament, une pharmacie : available / low / out), `get_medicine_stock_levels` (carte `?m=`), `get_pharmacy_hours` (horaires du jour, jamais qui travaille) ; temps réel citoyen par diffusion vide `realtime.send` sur `medicine-level:<id>` ; test 25 lignes. Anciens tests mis à jour (013, 015–018, 021, 023). Interface : `/p/:id` recherche d'un seul médicament + horaires (plus de liste) ; « صيدليتي » retiré côté citoyen, page `/account` (« أنت صيدلي؟ ادخل هنا » en bas) ; `PhoneField` (collage, message pendant la saisie) ; stock : une seule recherche + feuille « إضافة دواء » (répertoire → quantité + code-barres) ; « امسح بالكاميرا » à côté de chaque code-barres + bouton code-barres par médicament (`link_barcode`, l'ancien code reste valable) ; emplacement : ma position (épingle déplaçable + cercle de précision) / épingle à la main / lien Google Maps facultatif ; inscription avec e-mail déjà inscrit ; carte d'installation PWA (Android : `beforeinstallprompt` ; iPhone : explication ; masquée 7 j) ; `useBack` (écran précédent sinon parent) + fil d'Ariane sur ordinateur ; `pb-bottom-nav` (144 px + safe-area). Vérifié : SQL 001–025 en local (PGlite, tous les tests نجح), mise en page 390 px (Chromium, faux backend) | ✅ 024 (19/19 نجح) et 025 (25/25 نجح) appliquées le 2026-12-20, poussé ; ⏳ à tester sur téléphone |
| v2.15 | Retours téléphone n° 2 (2026-12-20), interface seule, pas de migration. **Carte d'installation** : jamais affichée avant de savoir (état « checking » → `display-mode: standalone`, `localStorage dawai.installed`, `navigator.getInstalledRelatedApps` avec `related_applications` dans le manifeste, 1,5 s max) ; ensuite elle reste (plus de fermeture ni de 7 jours) ; « لاحقاً » la réduit à une pastille ; disparaît à `appinstalled` (mémorisé) ; Android sans `beforeinstallprompt` → explication manuelle (⋮ ← تثبيت التطبيق). **Téléphone** : `PhoneField` (seul composant, toutes les pages) coupe à 8 chiffres hors +222 / 00222 / espaces, aussi au collage, compteur `n/8` | ✅ poussé ; ⏳ à tester sur téléphone |
| v2.16 | **Médicaments ajoutés par une pharmacie : visibles tout de suite, vérifiés après.** `026_pharmacy_medicines` : `medicines.source` (`registry` / `pharmacy`, calculé depuis `verified`), `hidden_at` / `hidden_by` (jamais lisibles par un client) ; un trigger interdit le prix officiel à un médicament `pharmacy` et le rend visible s'il passe dans le répertoire ; `medicine_visible` = toutes les pharmacies voient les médicaments `pharmacy`, sauf ceux masqués qu'elles n'ont pas ; citoyen : `search_medicines` (+ `source`), page, niveau, carte, pharmacies ouvertes ; masqués exclus partout (RLS « medicines: public read » = `hidden_at is null`, + membres qui l'ont en stock et superviseurs). `similar_medicines` (pg_trgm, « هل تقصد…؟ »), `add_medicine` : 50 ajouts à la main / 24 h / pharmacie (`daily_limit_reached` ; l'import de fichier n'est pas compté). Superviseurs : `admin_pharmacy_medicines`, `admin_merge_candidates`, `set_medicine_hidden`, `merge_medicine` (stock additionné, codes-barres et réservations déplacés, copie supprimée), journal `medicine_hidden/shown/merged`. Fonctionne avec ou sans répertoire appliqué. Test 39 lignes ; anciens tests mis à jour : 003 → 25 (cassé depuis 025), 006 18, 018 80, 025 25 ; 015 → 79 (+5 fonctions gardées). Interface : badge « ليس في المرجع الوطني » (recherche, carte, page médicament, sans prix officiel) ; « إضافة دواء » → « هل تقصد…؟ » avant de créer ; `/admin/medicines` (récents d'abord, masquer / afficher, fusionner) dans le menu superviseur | ✅ 026 appliquée le 2026-12-20 (39/39 نجح ; 015 79, 025 25, 003 25), poussé ; ⏳ à tester sur téléphone |
| v2.17 | **App Android (Capacitor 9.2)** dans `web/android` : `mr.dawai.app` « دوائي », icônes/splash depuis `design/` (tuile blanche sur navy), plugins app (retour : feuille ouverte → écran précédent → quitter), status-bar, splash-screen, geolocation (`lib/location.ts`, seul lecteur de position, web + app). Dans l'app : pas de service worker ni carte d'installation ; liens e-mail/partage → site public (`lib/native.ts`). APK debug par GitHub Actions (`android.yml`, release `android-latest`), secrets `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` (+ `VITE_MAPTILER_KEY`, `ANDROID_DEBUG_KEYSTORE_BASE64` facultatifs). Guide : `docs/ANDROID.md` | ⏳ poussé ; secrets à ajouter, puis 1er build et test sur Samsung |
| v2.18 | **Prix de vente + statistiques.** `027_sales_stats` : `inventory.sale_price` (MRU, > 0, 2 décimales, jamais lu par un citoyen) ; anciens stocks sans prix gardés (bandeau « X sans prix » + filtre `?filter=noprice`). `private.sales` (aucun accès client) : une ligne par vente (`sell_medicine`) et par réservation remise (`mark_reservation_collected`), avec le prix unitaire du moment ; **avant 027 aucune vente n'était enregistrée** → seules les réservations remises sont recopiées, sans prix (comptées, hors chiffre d'affaires). Prix écrit par `set_stock` / `add_medicine` (+ `p_sale_price` facultatif, anciens appels inchangés), `set_sale_price`, `import_stock_batch` (clé `price` ; sinon prix déjà en stock ; sinon prix officiel). `pharmacy_catalog` + `official_price` ; `merge_medicine` déplace aussi les ventes ; FK ventes → médicament sans cascade (l'annulation d'import garde un médicament vendu). Statistiques **propriétaire seulement** (employés : rien, choix le plus simple) : `pharmacy_stats(pharmacie, du, au)` (jours de Nouakchott, 366 max : CA, ventes, boîtes, période précédente, top 10 boîtes / CA, par jour, par heure, réservations, alertes de stock, par employé) et `pharmacy_sales` (CSV). Test 34 lignes ; 015 → 82. Interface : prix obligatoire dans « إضافة دواء » (prérempli avec le prix officiel), crayon sur chaque ligne du stock, prix dans l'ajout depuis `/pro/sell` ; import : colonne « prix de vente » (prix d'achat ignoré), prix manquants demandés avant d'appliquer, modèle .xlsx avec la colonne ; carte « الإحصائيات » dans `/pro` (CA du jour + flèche vs hier) → `/pro/stats` (période, 4 chiffres, barres SVG par jour / heure, top, stock, réservations, employés, export CSV). Vérifié : SQL 003–027 en local (PGlite, tout نجح), 390 px et ordinateur (Chromium, faux backend). Limite : l'annulation d'un import ne remet pas les anciens prix | ✅ 027 appliquée le 2026-12-21 (34/34 نجح ; 015 82, 026 39, 003 25), poussé ; ⏳ à tester sur téléphone |
| v2.19 | **Hors ligne (citoyen seulement)**, demandé le 2026-12-21. Étapes : (1) `028_offline` + test ; (2) stockage local `idb-keyval` 6.3.0 (~600 o, plus léger que Dexie 4.4.7) dans `web/src/data/offline/` : répertoire (complet une fois, puis delta `offline_catalog(since)`), pharmacies + horaires + garde, dernier niveau connu par médicament cherché avec son heure ; synchro silencieuse à chaque retour en ligne ; recherche locale ; (3) interface hors ligne : bandeau « sans internet, données d'il y a X », niveaux pâles + « mis à jour il y a… », bouton « appeler » (`tel:`) mis en avant ; (4) réservation hors ligne : file locale « pas encore envoyée », envoi automatique une seule fois (`p_client_key`), « si c'est urgent, appelez », confirmation si > 1 h ; (5) chemin : flèche + distance (GPS `lib/location.ts`, boussole si disponible), « ouvrir dans Google Maps », carte = tuiles en cache + message ; (6) service worker web : coquille de l'app en cache (jamais de données Supabase) ; Capacitor : données seulement. Rien du pharmacien n'est stocké. **028** : `medicines.updated_at` (+ trigger sur les seules colonnes envoyées ; une colonne générée ne peut pas figurer dans le WHEN d'un trigger BEFORE), `offline_catalog(since)` (tableaux compacts, `total` pour détecter une suppression → rechargement complet, chevauchement 2 min), `offline_pharmacy_hours()` (hier → demain), `reservations.client_key` + `create_reservation(…, p_client_key)` (même clé = même réservation, `replayed`). Test 24 lignes ; 015/016/017/025 : 2 fonctions publiques de plus. Vérifié en local (PGlite, 001–028, tous les tests نجح) | ⏳ 1/6 ✅ 028 appliquée le 2026-12-21 (24/24 نجح ; 015 82, 025 25) ; 019 corrigé (3/3, `set_medicine_hidden` = superviseur) ; ⏳ 2/6 (à tester) : `web/src/data/offline/` (`db.ts` idb-keyval, clés préfixées `v1:` ; `network.ts` `remoteOrLocal` : hors ligne connu → copie locale, sinon serveur avec délai 8 s puis copie locale ; `catalog.ts` synchro + recherche locale ; `cache.ts` pharmacies, statuts, horaires, dernier niveau (100 médicaments / 500 paires, `cached_at`) ; `sync.ts` au démarrage +3 s, au retour en ligne, au retour à l'écran ≥ 10 min). `searchMedicines`, `getMedicine`, `getPharmacies`, `getPharmacy(Status)(es)`, `getMedicineAvailability`, `getMedicineStockLevels`, `getPharmacyMedicineLevel`, `getPharmacyHours` : copie locale si pas de connexion ; écrans inchangés. Vérifié Chromium 390 px, faux backend ; ✅ 3/6 : bandeau `citizen/OfflineBanner.tsx` (pages citoyen, « sans internet » ou « connexion faible » quand la couche de données a servi la copie locale, depuis X), `<Ago>` (`Intl.RelativeTimeFormat`, chiffres latins), `hooks/useOnline.ts` ; `/m/:id` et `/p/:id` : niveaux pâles + « mis à jour il y a… », bouton « appeler » en premier (barre du bas, cartes, page pharmacie), « Réserver » masqué hors ligne en attendant 4/6 ; `useLiveQuery` recharge à chaque retour en ligne ; ✅ 4/6 : `data/offline/outbox.ts` (`reserveOrQueue` : hors ligne, erreur réseau ou pas de réponse en 16 s → file locale avec `client_key` ; `flushOutbox` au démarrage, au retour en ligne, au retour à l'écran, une exécution à la fois + Web Locks entre onglets, nouvel essai 30 s ; plus d'une heure → question avant l'envoi ; refus du serveur → « non accepté » + motif). Feuille de réservation hors ligne : note, « si c'est urgent, appelez » + bouton, « enregistrer et envoyer au retour de la connexion » ; `/r` : section « pas encore envoyées » (appeler, envoyer, annuler) ; ✅ 5/6 : carte « Le chemin vers la pharmacie » sur `/p/:id` (`citizen/WayFinder.tsx`, démarrée par un toucher : `watchPosition` ajouté à `lib/location.ts`, toujours seul lecteur de position, plugin dans l'app ; flèche + distance + 8 directions ; boussole `hooks/useCompass.ts` : `deviceorientationabsolute` Android, `webkitCompassHeading` iPhone après permission, sinon flèche par rapport au nord ; « arrivé » sous 40 m) ; « Ouvrir dans Google Maps » = `geo:` sur Android (`mapsAppUrl`), lien https ailleurs ; carte hors ligne : tuiles du cache du navigateur, note `.map-offline-note` si une tuile manque ; ✅ 6/6 : `public/sw.js` garde les **fichiers de l'app** (HTML, JS, CSS, polices arabe/latin, icônes) : liste + version écrites au build par le plugin `dawai-sw` de `vite.config.ts` (56 fichiers, ~2,1 Mo ; scripts > 300 Ko — visage, code-barres, import — gardés seulement une fois utilisés) ; pages : réseau d'abord (4 s) puis app enregistrée puis `offline.html` ; `/assets/` : cache d'abord (jamais un `index.html` servi à la place d'un script) ; **toute requête d'une autre origine (Supabase, tuiles) n'est jamais touchée ni stockée**. Plus besoin de changer `VERSION` à la main. App Android : pas de service worker, IndexedDB seulement. Vérifié Chromium 390 px, build de production + faux backend : rechargement hors ligne de `/`, `/m/:id`, `/p/:id`, `/r`, `/map` OK, recherche hors ligne OK, 0 entrée d'une autre origine dans le cache |
| v2.20 | **Ventes à grande échelle** (milliers de pharmacies, millions de ventes par an), demandé le 2026-12-21. **`029_sales_partitions`** : `private.sales` partitionnée par mois (RANGE sur `sold_at`, mois de Nouakchott = UTC) : copie de toutes les lignes, la migration s'arrête si nombre / totaux / md5 diffèrent (chiffres gardés dans `private.migration_checks`) ; partitions du mois de la première vente à +36 mois + `sales_default` (rien ne se perd) ; clé primaire `(id, sold_at)` ; `reservation_id` n'est plus unique (impossible sur une table partitionnée) → `mark_reservation_collected` ne change la réservation que si elle est encore « accepted » ; RLS + aucun privilège sur le parent et **chaque** partition (`private.close_sales_partition`). Index parent : `(pharmacy_id, sold_at)`, `medicine_id`, `sold_by`, `reservation_id`. Résumés tenus par un trigger (insert / update / delete, fusion, compte supprimé, date déplacée) : `private.sales_daily` (pharmacie, jour, médicament : ventes, boîtes, CA, ventes et boîtes sans prix à part) et `private.sales_hourly` (pharmacie, jour, heure, vendeur — nécessaire pour « par heure » et « par employé », sinon le résultat changerait) ; `private.rebuild_sales_summary(du, au)`. `pharmacy_stats` lit seulement les résumés (même texte JSON que 027, vérifié 1/3/7/30/90/366 jours ; égalités « par employé » départagées par `user_id`) ; `pharmacy_sales` (CSV) lit toujours les ventes. Superviseur : `sales_partitions()` / `add_sales_partitions(mois)` (mois **sans trou** depuis le mois en cours ; une vente d'un mois sans partition attend dans DEFAULT puis y est déplacée, résumés de ce mois recalculés) ; bandeau dans `/admin` sous 6 mois (`admin/SalesPartitionsAlert.tsx`, « ajouter 12 mois »). SQL Editor : `select private.add_sales_partitions(12);`. Test 27 lignes ; 015 → 84 (2 fonctions publiques). Mesuré en local (PGlite, 1 M de ventes, 200 pharmacies dont une à 100 000) : voir « Ventes — valeurs mesurées » | ⏳ 1er collage refusé (2026-12-21, PG 17.12) : `42P01 relation "private.sales_split" does not exist` — la table créée sous `sales_split` puis renommée ; cause la plus probable : la ligne « enable row level security » que le SQL Editor ajoute à la fin pour une nouvelle table (reproduit en local, rien n'était resté). Corrigé : l'ancienne table devient `sales_027`, la nouvelle est créée directement sous `private.sales` avec RLS juste après ; aucune table du fichier n'est renommée. Vérifié PG 17.5 (PGlite 0.3, `check_function_bodies = on`) et PG 19 ; échec forcé en fin de fichier = aucune trace. ✅ 029 appliquée le 2026-12-21 (résumés reconstruits : 6 lignes jour, 3 heure ; 029 27/27, 015 84/84, 027 34/34 نجح), poussé |
| v2.21 | **Inscription sans double saisie** (demandé le 2026-12-21 : « le nom de la pharmacie est demandé deux fois »). Avant : `/signup` demandait « Nom complet » (le nom de la personne, compris comme celui de la pharmacie), puis `/pro` (choix propriétaire / employé), puis `/pro/create` tout vide. Maintenant : `/signup` demande « vous êtes : propriétaire / employé » ; propriétaire : nom de la pharmacie, quartier, téléphone de la pharmacie, son propre nom, e-mail, mot de passe → `user_metadata` (`signup_role`, `pharmacy` {name, quartier, phone en 8 chiffres}, `full_name` → `profiles` par le trigger de 001) ; employé : son nom (+ `join_code` s'il vient d'un lien d'invitation : `RequireAuth` garde maintenant `?code=` et `/login` le passe à `/signup`). Après confirmation, `/pro` sans pharmacie va **directement** à `/pro/create` (propriétaire : le connu en résumé + « modifier », seule la localisation est demandée ; adresse facultative, WhatsApp = téléphone par défaut) ou à `/pro/join?code=` (employé) ; l'écran de choix reste pour les anciens comptes. Brouillon enregistré au fil de la saisie (`savePharmacyDraft` = `auth.updateUser`, localisation comprise) → page fermée, autre appareil ou app Android : on reprend où on s'était arrêté ; effacé après `create_pharmacy`. Pas de flèche retour sur la page choisie à l'inscription (elle bouclait) ; liens « rejoindre avec un code » / « créer » et « réglages ». `PhoneField` : `onBlur` de l'appelant ajouté au sien. Pas de migration (le serveur revérifie tout dans `create_pharmacy`). Vérifié Chromium 390 px, faux backend : inscription propriétaire, premier login → `/pro/create`, réouverture (localisation gardée), création + brouillon effacé, employé par lien (code prérempli), e-mail déjà utilisé (message inchangé) | ✅ poussé ; ⏳ à tester avec un nouvel e-mail |
| v2.22 | **Lien Google Maps court (bouton « Partager »)** : « aucun emplacement » sur `maps.app.goo.gl/…` (2026-12-21). Cause : la redirection se faisait bien (côté serveur), mais Google renvoie maintenant `google.com/maps/search/18.053518,+-15.931543/…`, forme qu'aucun motif ne lisait. `resolve.ts` : motif `/search|place/lat,[+ ]lng` ; liste blanche stricte (https, `maps.app.goo.gl/…`, `goo.gl/maps/…`, `[www.]google.<tld>/maps…`, `maps.google.<tld>` ; ni identifiant, ni port ; seuls les goo.gl sont ouverts, 5 redirections max, toute redirection hors liste refusée) ; `isShortLink`. `index.ts` : réponse `{lat, lng}` seulement, compte connecté non anonyme exigé (`sign_in_required`), 20 liens / 10 min par compte en mémoire de l'instance (`too_many_requests`). Le même `resolve.ts` est importé par le web (`web/src/lib/mapsLink.ts`) : lien long ou « lat, lng » lu dans le navigateur, seuls les liens courts appellent la fonction. Échec : message + bouton « placer l'épingle à la main ». Tests : `node --test supabase/functions/resolve-maps-link/` (9) ; Deno 2.9.9 local (`npx deno`) : vrai lien → 18.053518, -15.931543, autre site 400, sans jeton 401 ; Chromium 390 px, faux backend : lien long sans appel, lien court → fonction → épingle, échec → bouton épingle, autre site refusé | ✅ web poussé (`15398b1`) ; ⏳ redéployer la fonction (v2.23) |
| v2.23 | **`resolve-maps-link` vérifie l'appelant elle-même** (2026-12-21) : `GET {SUPABASE_URL}/auth/v1/user` avec le jeton de la requête + `apikey` → marche avec HS256 et les nouvelles clés ECC (P-256) ; anonyme, clé publishable seule, jeton faux ou expiré = 401. L'option de la plateforme « Verify JWT with legacy secret » peut donc être éteinte (elle refuse les jetons ES256). Tests `index.test.ts` 10/10 (faux Auth), `deno check` OK | ✅ poussé (`778b9ff`) ; ⏳ utilisateur : Code → remplacer `index.ts` + `resolve.ts` → Deploy updates, puis éteindre l'option, tester `maps.app.goo.gl/mJBrC3yskPYcGJY67` |
| v2.24 | **`030_phone_invites`** : `profiles.phone` (+222, lu seulement par le propriétaire via `team_phones`, colonne retirée du `select` client), `handle_new_user` lit `phone` des métadonnées, `set_my_phone` / `my_phone`, `private.phone_invites` + `invite_by_phone` (propriétaire, 50/jour, n'ajoute personne). Web : inscription (téléphone ; propriétaire : « même numéro que la pharmacie » coché par défaut), `/pro/join` demande le numéro aux anciens comptes, `/pro/team` : « inviter par téléphone » en premier (lien `wa.me/222…` + message arabe avec nom et lien `/pro/join?code=`), e-mail en second, « هذا هو الرقم الذي دعوته » sur la demande. Test 11 lignes ; 015 → 88 | ✅ collée (Success, test 11/11) et poussée (`54d528a`) |
| v2.25 | **`031_manual_payments`** : paiement manuel (Bankily, Masrvi, Sedad), 1000 MRU/mois = `subscription_settings.price_mru` ; numéros de réception par moyen (colonnes de la même ligne) ; `private.payment_requests` (montant calculé au serveur et figé, n° de transaction normalisé, unique par moyen parmi les non refusées, 2 en attente max) ; reçu optionnel : bucket privé `payment-receipts` 2 Mo images, `<pharmacie>/<demande>.jpg`, une fois, tant qu'elle attend ; politiques `storage.objects` (propriétaire / superviseur). Superviseur : `/admin/payments` (en attente d'abord, confirmer = + mois depuis la fin en cours ou aujourd'hui, refuser avec motif, réglages), tout dans `admin_log`. Pharmacien : formulaire + historique (statut, motif) sur `/pro/subscription` ; le code d'activation reste en second. Photo réencodée en JPEG ≤ 1600 px (retire la position GPS). Test 18 lignes ; 015 → 96 | ✅ collée (Success, test 18/18, 015 → 96) et poussée (`ecff3ff`) ; ⏳ utilisateur : numéros de réception dans `/admin/payments` |
| v2.26 | Lien « لوحة المشرف » pour les superviseurs seulement : barre latérale du pharmacien, bandeau fin en haut sur téléphone (la barre du bas est pleine), réglages ; un seul appel `is_admin` par compte (`pro/adminFlag.ts`). Onglets superviseur défilants sur téléphone (plus de noms coupés). Revue : aucun champ demandé deux fois trouvé en plus de v2.21 ; textes latins visibles = noms de produits (Google Maps, Excel, CSV) et exemples de saisie seulement | ✅ poussé (`e784c5a`) |
| v2.27 | **Performance** : seul l'accueil citoyen est dans le premier téléchargement ; toutes les autres pages en `lazy` (carte/Leaflet, pages citoyen, auth, tout `/pro` et `/admin`), rechargement unique si un nouveau déploiement a supprimé un fichier. Accueil : **365 → 264-270 Ko gzip** (JS+CSS ; objectif < 400). Visage (Human) et code-barres (ZXing) : jamais chargés sur l'accueil ni sur `/pro` (vérifié). Stock : pages de 50 + « عرض المزيد » ; feuille « إضافة دواء » : recherche arrêtée aux 12 premiers + « اكتب حروفاً أكثر », `useDeferredValue`. Service worker : version = empreinte des fichiers (déjà automatique) + `updateViaCache: 'none'` + vérification au retour au premier plan (1×/h) | ✅ poussé (`7eb961b`) |
| v2.28 | **`032_push_notifications`** (préparation) : `private.push_tokens` (5 par compte, suit le dernier compte), `public.push_outbox` (RLS, aucun privilège client ; en `public` pour le Database Webhook), triggers : nouvelle réservation → membres **actifs** (le plus simple), acceptée / refusée → le citoyen, fin d'abonnement dans 3 j → propriétaire (`queue_subscription_reminders`, pg_cron 1×/jour, une fois par date de fin). `push_claim` / `push_done` service_role seulement. Edge Function `send-push` (FCM HTTP v1, JWT RS256 WebCrypto, compte de service = secret Supabase, en-tête `x-dawai-push-secret`, textes ar/fr/en par appareil, jetons morts supprimés), tests 4/4. App : `@capacitor/push-notifications` 9.0.2, carte douce (rien demandé avant « تفعيل »), après connexion du pharmacien et sur le suivi d'une réservation en attente ; `POST_NOTIFICATIONS` ; `google-services.json` depuis le secret GitHub `GOOGLE_SERVICES_JSON_BASE64` (`VITE_PUSH_ENABLED`). Pas à pas : `docs/PUSH.md`. Test 11 lignes ; 015/016/017/025 : exceptions + 2 (comptes inchangés) | ⏳ commit local `29803fd`, reste local jusqu'à la configuration Firebase |
| v2.29 | **Formulaires : nos messages, plus ceux du navigateur** (2026-12-22). `components/Form.tsx` `<Form>` : `noValidate`, contraintes gardées (`required`, `minLength`, `type="email"`…) ; à l'envoi, chaque champ refusé reçoit `invalid` et affiche la raison sous lui-même (`TextField`, `PasswordField`, `SelectField`, `PhoneField`) dans la langue de l'app (`t.validation`, ar/fr/en) ; un `<input>` simple → alerte en fin de formulaire avec son libellé ; espaces seuls = vide. Les 19 formulaires passent par `<Form>`. `/pro/team` : « دعوة برقم الهاتف » seule visible, l'e-mail derrière « أو أضف بالبريد » ; un numéro tapé dans la case e-mail est déplacé (à l'envoi) vers la case téléphone + « يبدو أنه رقم هاتف ». Chromium 390 px, faux backend : connexion vide / e-mail faux, inscription vide (5 messages + téléphone), numéro déplacé + lien WhatsApp, e-mail valide → `add_worker_by_email`. Aucune migration | ✅ poussé (`8e88553`) |
| v2.30 | **`033_member_departure`** (indépendante de 032, placée avant elle dans l'historique) : `remove_member(pharmacie, user)` (propriétaire ; jamais lui-même : `owner_cannot_be_removed` ; un employé : `not_owner`) et `leave_pharmacy(pharmacie)` (employé ; le propriétaire : `owner_cannot_leave`). Même effet : la ligne `pharmacy_members` est supprimée (tout accès vérifie cette ligne : stock, vente, demandes, statistiques, présences ; son planning part avec), présence ouverte fermée maintenant, empreintes faciales supprimées ; ventes (`sold_by`) et présences passées gardées. `private.member_departures` (qui, comment, par qui, quand ; noms copiés) + `former_members(pharmacie)` (propriétaire ; `back` = revenu) ; `admin_log` : `member_removed` / `member_left`. La politique de suppression directe ne vise plus que les demandes en attente. Retour = nouvelle demande (code / invitation) à accepter. Web : « إزالة » + feuille de confirmation, « أعضاء سابقون » sur `/pro/team`, « مغادرة الصيدلية » dans les réglages de l'employé (puis `/pro` : rejoindre / créer), « عامل سابق » sur les présences et les ventes par membre, adhésion relue sur `not_member` et au retour au premier plan. Test 22 lignes ; 015 → 99 (avec ou sans 032, dans les deux ordres) | ⏳ commit local `0a500ef`, à coller puis pousser |
| v2.31 | **À faire plus tard : transfert de propriété** (le propriétaire ne peut ni partir ni être retiré tant qu'il n'a pas transmis la pharmacie à un employé actif) | ⏳ |
| v2.32 | **Plus de boutons « قريباً »** (2026-12-22). Drapeau unique `VITE_FEATURE_AI` (`web/src/lib/features.ts`, éteint par défaut ; Vercel : variable `1` puis Redeploy) : cache « صوّر وصفتك », la carte « المساعد » et « نبّهني » (×2, page du médicament : pas encore d'alertes côté serveur) — code gardé. Bouton central de la barre citoyenne = **« امسح الدواء »** → scanner existant → `/m/:id` ; code-barres inconnu → message + recherche par nom dans la même feuille. Raccourcis de l'accueil : 3 (مناوبة الآن، الخريطة، حجوزاتي), 4 avec le drapeau. Revue pro / admin / routes : aucun autre bouton mort. Aucune migration | ✅ poussé |
| v2.33 | **Sans migration.** Notifications Android invisibles (build #16 : carte absente, `push_tokens` vide). Build vérifié sain (`VITE_PUSH_ENABLED: 1` dans « Build the web app », `processDebugGoogleServices` exécuté). Cause côté app : la carte ne s'affiche que si la permission est `prompt` (pas « plus tard ») ; si elle est déjà `granted` (Android ≤ 12, ou accordée avant), l'enregistrement est silencieux et toute erreur (Firebase ou `register_push_token`) n'allait que dans `console.warn`. Correctif : `enablePush` attend le jeton **enregistré sur le serveur** (20 s max) et garde la vraie erreur (`dawai-push-error`) ; `dawai-push-user` = compte du jeton ; `/pro/settings` → « الإشعارات على هذا الهاتف » (مفعّلة / غير مسجّلة / ممنوعة / indisponible) + « تفعيل / إعادة التسجيل » + dernière erreur ; si bloquées : plugin natif local `DawaiSettings` (`AppSettingsPlugin.java`) ouvre les réglages de notifications de l'app ; la carte affiche l'erreur au lieu de disparaître | ⏳ à tester sur Samsung (APK suivant) |
| v2.34 | **Sans migration.** Build #17 : « الإشعارات على هذا الهاتف » bloqué sur « جارٍ التحقق… ». Build vérifié sain (`cap sync` en CI trouve `@capacitor/push-notifications@9.0.2`, `capacitor-push-notifications` compilé, `processDebugGoogleServices` exécuté ; les fichiers générés locaux sont anciens mais régénérés en CI). **Cause** : `load()` résolvait une promesse avec le proxy du plugin (`.then((m) => m.PushNotifications)`) ; le proxy Capacitor répond à toute propriété, `then` compris → appel natif « then » sans réponse → **aucun appel push n'a jamais abouti** (canaux, permission, jeton : explique aussi `push_tokens` vide au build #16). Correctif : `load()` renvoie `{ push }` ; délai 8 s par appel natif (`PushNoAnswerError` : checkPermissions / register / événement registration ; requestPermissions 60 s, la personne lit la question) → « لم يرد نظام الإشعارات » + étape exacte + « إعادة المحاولة » ; ligne technique : `Capacitor.isPluginAvailable('PushNotifications')` + version (`App.getInfo`) | ⏳ à tester sur Samsung (build suivant) |
| v2.35 | **Sans migration.** Dictionnaire prédictif des noms de médicaments (`web/src/lib/suggest.ts`, `pro/MedicineSuggestBox.tsx`) : suggestions dès la 2ᵉ lettre, tolérant aux fautes (trigrammes), insensible à la casse et aux accents ; ordre : mon stock, puis les plus vendus de la pharmacie, puis le registre national ; nom, forme/dosage, fabricant ; flèches + Entrée ; debounce 200 ms, 10 résultats. Branché : ajout, vente par nom, lier un code-barres, correction d'import. **Limite** : les plus vendus (`pharmacy_stats`, top 10 sur 90 jours) sont réservés au propriétaire : l'employé n'a pas ce palier | ⏳ à tester |
| v2.36 | **Sans migration.** Sauvegarde (`/pro/settings`, propriétaire) : un fichier xlsx (stock, lots, ventes de la période choisie, équipe), téléchargement ou partage Android ; texte « أين بياناتي؟ ». Plan de sauvegarde serveur ci-dessous (pas encore fait). La feuille « lots » et les colonnes « sans date / expirées » dépendent de 034 | ⏳ à tester |
| v2.37 | **`034_expiry_batches`** : lots datés par médicament (`private.stock_batches`), somme ≤ quantité, le reste = « sans date » ; vente FEFO (scan, par nom, réservation retirée) ; un lot expiré n'est jamais vendu ni compté pour le citoyen ; RPC `add_stock_batch`, `discard_batch`, `medicine_batches`, `stock_expiry_summary`, `expiring_batches` ; import avec colonne de date ; rappel push quotidien `expiry_soon` (pg_cron `dawai-expiry-daily`, 00:05) : 1/jour/pharmacie, même lot pas avant 7 jours. Web : date obligatoire à l'ajout, ligne de péremption, feuille des lots, page `/pro/expiry` + carte sur `/pro`. Test 55 lignes. **Limite** : annuler un import rend la quantité mais pas les lots remplacés | ✅ collé (test 55/55, cron ajouté, send-push redéployé) ; web poussé |
| v2.32 | **Sans migration.** (1) Dernier « mode » (citoyen / pharmacien) gardé dans `localStorage` (`dawai-mode`, `web/src/lib/mode.ts`) ; au lancement de l'app installée (APK ou PWA, pas un onglet) sur `/`, `LaunchRedirect` va à `/pro` si mode = pharmacien, session ouverte et membre **actif** (sinon reste sur `/` et repasse en mode citoyen ; 3 s max hors ligne). Une notification ouverte l'emporte (jamais écrasée). Boutons : « واجهة المواطن » dans `/pro` (barre latérale + bandeau mobile), « صيدليتي » sur l'accueil (mémorise le mode pharmacien) ; retour Android sur `/pro` quitte l'app. (2) Canaux Android créés **au démarrage** (`setupPushChannels`) : `dawai_bookings` (importance 5, son, vibration, écran de verrouillage) et `dawai_general` (4) ; anciens `reservations` / `general` supprimés (un canal ne se modifie plus une fois créé) ; canal par défaut FCM dans le manifeste. `send-push` : `channel_id` = `dawai_bookings` / `dawai_general`, `notification_priority` HIGH, visibilité publique. **Ordre : installer le nouvel APK, puis redéployer `send-push`** | ⏳ à tester sur Samsung |
| v2.38 | **`035_admin_mfa_annual`** (2026-12-23). **Superviseur séparé** : compte sans pharmacie ; `/admin` sans session = connexion superviseur (plus de `/login` pharmacien) ; un superviseur sans pharmacie n'arrive jamais sur « créer / rejoindre » (`/pro` et le lancement de l'app l'envoient à `/admin`) ; barre latérale sans lien « فضاء الصيدلي ». **Double vérification** (Supabase MFA, TOTP) : `private.is_admin()` exige une session `aal2` dès qu'un facteur TOTP est vérifié (un seul endroit, donc toutes les fonctions superviseur) ; `public.admin_status()` ; page `/admin/security` (QR + clé + code) ; écran du second facteur à la connexion ; bandeau tant que rien n'est lié. **Abonnement annuel seulement** : `annual_price_mru` (défaut = ancien prix × 12), `private.pharmacy_prices` (prix spécial par pharmacie, `admin_set_pharmacy_price`, journalisé), paiements 12 mois uniquement (`invalid_months` sinon ; montant figé au serveur), `payment_options(pharmacie)` et `my_subscription` ne donnent le montant qu'au **propriétaire** ; codes d'activation = 365 jours ; anciennes demandes (1/3/6 mois) toujours confirmables. Tests : 035 = 17 lignes ; 023 = 52, 031 = 18, 015 = 106 (anciennes attentes adaptées au prix annuel). SQL du compte : `supabase/manual/make_admin.sql` | ✅ collé (test 17/17, make_admin vérifié) ; web poussé |
| v2.39 | **`036_purchase_cost_profit`** (2026-12-23). **Prix d'achat par lot** (`stock_batches.unit_cost`, optionnel ; même lot ajouté deux fois = moyenne pondérée, inconnu si un côté est inconnu) ; saisi à l'ajout (nouveau médicament, médicament du catalogue, feuille des lots, page de vente) avec **deux champs liés : prix d'achat ⇄ marge sur achat %** `(vente − achat) ÷ achat` (`CostField`) ; **`add_stock_batch` ouvert à tout membre actif** (un employé reçoit des boîtes et saisit le prix d'achat ; il ne peut pas fixer le prix de vente : `not_owner`). **À chaque vente** (`sell_medicine`, réservation retirée) : `private.sales.unit_cost` = prix d'achat des boîtes prises en FEFO (moyenne pondérée ; **null** dès qu'une boîte n'a pas de prix, ex. stock sans date). `sales_daily` : `cost`, `costed_revenue`, `costed_count` (rebuild inclus). **Bénéfice = chiffre d'affaires − coût des ventes qui ont les DEUX prix** ; les autres sont comptées à part (`uncosted_sales`) et notées. **`private.can_see_profit(pharmacie)`** = la seule fonction qui décide (aujourd'hui le propriétaire ; ajouter le superviseur / observateur plus tard = changer cette fonction). `pharmacy_stats` : bloc `profit` (bénéfice, marge %, coûts) + `top_by_profit` ; `/pro/stats` : cartes Bénéfice / Marge / Le plus rentable + note ; CSV et sauvegarde Excel : colonnes prix d'achat / coût / bénéfice (propriétaire) ; `medicine_batches` donne `unit_cost` au propriétaire seulement. **Citoyen** : `get_medicine_availability` et `get_pharmacy_medicine_level` renvoient le **prix de vente de la pharmacie pour CE médicament** (page médicament + page pharmacie, à côté du prix officiel) ; jamais de liste (025), jamais de prix d'achat ni de bénéfice. **Import** : colonne « prix d'achat » reconnue par son titre (jamais devinée) ; **avertissement par ligne et en tête** quand une date de péremption est déjà passée (les boîtes sont enregistrées périmées). Tests : 036 = 21 lignes ; adaptés : 025 (clé `sale_price`), 029 (bloc `profit` retiré avant comparaison), 034 (employé / autre propriétaire) | ✅ collé (test 21/21 ; 023 → 52, 031 → 18) ; web poussé |

Détail, décisions et ordre de collage de v2.10 à v2.13 : `docs/REPORT-2026-12-20.md` ; de v2.23 à v2.28 : `docs/REPORT-2026-12-21.md`.

Contrastes v2 mesurés : navy/lime 11,1:1 ; teal-dark sur teal-soft 4,7:1, sur blanc 5,2:1 ; slate sur blanc 5,1:1, sur mist 4,6:1 ; warn-ink/warn-soft 5,4:1 ; danger/danger-soft 5,8:1 ; on-navy 10,2:1 ; on-navy-muted 7,9:1. `teal` (#16B3A3) = 2,6:1 sur blanc → jamais pour du texte ; icône blanche sur teal (bouton central) 2,6:1, accepté car toujours accompagnée de son libellé.

**Règle SQL Editor (029)** : ne jamais renommer une table créée dans le même fichier, et activer RLS sur chaque nouvelle table juste après sa création, sous son nom final (l'éditeur peut ajouter `alter table … enable row level security` en fin de script pour une table qu'il croit sans RLS). Le script entier est une seule transaction implicite (pas de `begin`/`commit` dans les fichiers).
Tests locaux : PGlite 0.6 = PG 19 ; pour PG 17 (comme Supabase) PGlite 0.3 (17.5), où 004/005/015_clock/017 plantent (bug `vector` de cette version, pas du projet).

## Ventes — valeurs mesurées (2026-12-21, PGlite 0.6.3 sur le laptop, 1 M de ventes sur 365 jours)
200 pharmacies (la n° 1 fait 10 % des ventes : 100 000 / an ≈ 270 / jour ; les autres ≈ 4 500 / an ≈ 12 / jour), 2 000 médicaments (les plus courants vendus bien plus souvent). Médiane de 5 appels de `pharmacy_stats` :

| Période | 028 (ventes brutes) grosse / petite | 029 (résumés) grosse / petite |
|---|---|---|
| 1 jour | 5,4 / 1,1 ms | 5,1 / 1,6 ms |
| 30 jours | 36,9 / 3,4 ms | 23,3 / 3,4 ms |
| 366 jours | 358 / 20,5 ms | 185 / 21,3 ms |

- Résumés : 965 000 lignes `sales_daily` + 828 000 `sales_hourly` pour 1 M de ventes (~300 Mo contre 237 Mo pour les ventes) : une petite pharmacie vend rarement deux fois le même médicament le même jour, donc le résumé journalier ne compresse presque pas. Gain réel : grosses pharmacies et longues périodes (×1,6 à ×1,9), et surtout **les statistiques survivent à l'archivage** des vieilles partitions.
- Coût d'une vente avec le trigger : ~0,14 ms de plus (1 000 ventes une par une : 139 → 277 ms). Reconstruction complète des résumés : 18 s pour 1 M.
- Si un jour le volume de résumés pèse : ajouter un résumé **mensuel** (pharmacie, mois, médicament) pour les périodes longues, ou partitionner aussi les résumés par année.

## Archivage des ventes (plan, pas encore fait)
Quand une partition mensuelle de `private.sales` a plus de 2 à 3 ans :
1. Fonction superviseur (ou Edge Function avec la clé serveur, jamais dans le front) qui exporte la partition en CSV (ou Parquet) compressé vers un bucket **privé** Supabase Storage `sales-archive/AAAA/MM.csv.gz`, avec nombre de lignes, totaux et md5 dans un manifeste.
2. Vérifier le fichier relu (même nombre, mêmes totaux), noter l'archive dans une table `private.sales_archives` (mois, chemin, lignes, totaux, md5, date).
3. `alter table private.sales detach partition ... concurrently`, puis `drop table` de la partition. Pas de trigger de suppression : `sales_daily` et `sales_hourly` **restent** intacts, donc `pharmacy_stats` donne toujours le même résultat pour les anciennes périodes.
4. `pharmacy_sales` (CSV détaillé) ne couvre plus les mois archivés : l'écran l'indique (« détail archivé, demander au superviseur »), restauration possible en réimportant le fichier dans une partition.
5. Ne jamais archiver un mois touché par une opération en cours (fusion de médicaments, suppression de pharmacie) ; la fusion devra alors aussi mettre à jour les résumés d'un médicament dont les ventes sont archivées (déjà le cas : elle passe par le trigger tant que les ventes existent ; après archivage, prévoir une mise à jour directe des résumés).

## Avant le lancement public (obligatoire)
- **CAPTCHA (Cloudflare Turnstile)** sur la connexion anonyme (Supabase Auth → Attack Protection) : la limite de 2 réservations actives est par utilisateur anonyme, et on peut en créer de nouveaux (Supabase limite seulement par IP).
- Fournisseur de tuiles de carte pour la production (politique d'usage OSM).
- **E-mail professionnel** : nom de domaine + Resend (domaine vérifié : SPF, DKIM, DMARC) + SMTP personnalisé dans Supabase Auth, à la place du SMTP Gmail actuel.
- **v2.8b** : import par Claude API pour le texte libre, les PDF et les photos (voir le tableau v2).

Demandé par l'utilisateur le 2026-12-20, **à ne pas exécuter maintenant** :
- **Deux environnements Supabase**
  - Le projet actuel devient `dawai-dev` (données d'essai, tests SQL).
  - Nouveau projet de production : toutes les migrations jouées depuis zéro, dans l'ordre, **sans aucune donnée de démonstration**. À prévoir : `003` insère le catalogue d'essai et `008` les pharmacies de démo ; il faudra les séparer (ou les retirer) avant.
  - Le répertoire national y est importé par `/admin/registry`, pas par SQL.
  - À refaire aussi dans le nouveau projet : Auth (URL de redirection, e-mails, connexions anonymes), Edge Functions, extensions, premier super_admin.
- **Vercel** : Production → nouveau projet ; Preview → `dawai-dev` (variables `VITE_SUPABASE_*` par environnement).
- **Rôles des superviseurs** (aujourd'hui `private.admins` n'a qu'un seul niveau)
  - `super_admin` : le propriétaire du projet ; gère les superviseurs.
  - `admin` : opérations courantes (répertoire, révision).
  - `viewer` : lecture seule (Ministère, syndicat).
  - Le rôle est vérifié côté serveur dans chaque RPC.
  - Journal de chaque action d'un superviseur (qui, quoi, quand), non modifiable depuis le client.
  - Page de gestion des superviseurs.

## Sauvegardes du serveur (plan, pas encore fait — demandé le 2026-12-23)
Aujourd'hui : **aucune sauvegarde automatique** (projet gratuit). Le bouton « نسخة احتياطية من بياناتي » (`/pro/settings`, propriétaire) ne sauvegarde que le stock, les ventes d'une période et l'équipe de **sa** pharmacie, en Excel : ce n'est pas une sauvegarde de la base.
1. **Au lancement : Supabase Pro** (25 $/mois par projet). Sauvegardes quotidiennes, conservées **7 jours**, restaurables depuis le tableau de bord. À activer **avant** la première vraie pharmacie (le projet de production, pas `dawai-dev`).
2. **Option PITR** (Point-in-Time Recovery, payante en plus, à partir de ~100 $/mois pour 7 jours) : restauration à la seconde près. Seulement si le volume de ventes ou un engagement envers les pharmacies le justifie ; sinon les sauvegardes quotidiennes suffisent au début.
3. **Copie hebdomadaire hors Supabase** (la plus sûre : un compte, un fournisseur et une clé différents de ceux de la base, donc une erreur ou un piratage côté Supabase n'efface pas aussi la copie) :
   - Un **GitHub Actions planifié** (une fois par semaine) lance `pg_dump` avec un **rôle Postgres dédié en lecture seule** (`backup_reader`, `select` seulement, sans `bypassrls` sur les données sensibles : la liste exacte des schémas à sauvegarder est à fixer) via le pooler Supabase. Le mot de passe est un secret GitHub, jamais dans le dépôt, et n'est pas le mot de passe `postgres`.
   - Le fichier est **chiffré avant de sortir du runner** avec `age` (clé **publique** dans le dépôt, clé **privée** gardée hors ligne par le propriétaire : un voleur du bucket ne lit rien). Obligatoire : la base contient des téléphones, des e-mails et les empreintes faciales.
   - Envoi vers un bucket **privé, versionné** chez un autre fournisseur (Cloudflare R2 ou Backblaze B2, quelques cents par mois), avec une clé d'accès qui ne peut qu'**écrire** (pas lire ni effacer) et une règle de conservation de 8 semaines.
   - **Test de restauration** tous les trimestres : déchiffrer, restaurer dans un projet vide, lancer les tests SQL. Une sauvegarde jamais restaurée n'est pas une sauvegarde.
   - Rien de cela ne se fait depuis cette session : l'utilisateur crée les comptes, les clés et les secrets ; Claude peut écrire le workflow et le script.

## Après le lancement
- **Version iPhone via Capacitor iOS** (demandé par l'utilisateur le 2026-12-22, **à ne pas exécuter maintenant**).
  - Coûts : compte Apple Developer **99 $ par an** ; build sur un Mac (ou GitHub Actions macOS) ; revue App Store.
  - **Déclencheur** : à activer quand les abonnements génèrent des revenus.

## Reconnaissance faciale — valeurs mesurées (2026-12-09, laptop de l'utilisateur, Chrome Linux)
- `@vladmandic/human` 3.3.6, backend **webgl**, modèles locaux dans `public/models/` (11,41 Mo) : `blazeface`, `facemesh`, `iris`, `faceres`. Recopie : `npm run models:copy`.
- **N = 1024** (faceres) → `vector(1024)` dans `004`.
- Chargement des modèles : 6 867 ms. FPS : 3,8–4,3 avec faceres à chaque image → **6,4 FPS, 158 ms/analyse** avec faceres à la demande.
- Similarité cosinus (celle de pgvector) : même personne 0,711–0,984 (0,711 / 0,758 avec lunettes, référence sans) ; autre personne 0,515 / 0,525. Après le défi (références multiples) avec lunettes : 0,739 → accepté.
- **Seuil d'acceptation : `FACE_MATCH_THRESHOLD = 0.65`** (cosinus, `src/dev/face.ts`) → à déplacer dans la fonction SQL de `check_in`.
- Comparaison = **meilleure similarité parmi toutes les références** de l'utilisateur.
- faceres ne tourne **que** pour une capture / comparaison, sur l'image pleine résolution (640 px) ; les images de suivi sont réduites à 320 px. Le seuil 0,65 a été mesuré en pleine résolution : garder ce réglage.
- Attention : `human.detect(input, config)` **fusionne** la config dans la config permanente → toujours préciser explicitement `description.enabled` et `filter.width` à chaque appel.

### Vivacité
- Clignement : ligne de base adaptative ; fermé sous 0,55 × base, rouvert au-dessus de 0,8 × base. Mesuré : 11 détectés pour 10 clignements, 0 faux positif à l'arrêt.
- Défi : 3 défis distincts tirés au hasard parmi `right`, `left`, `blink`, `look` ; 5 s chacun ; en cas d'échec, **nouvelle séquence aléatoire** après 1,5 s.
- Yaw : `YAW_TURN_DEG = 20`, `YAW_CENTER_DEG = 8`, maintien 3 images consécutives (clignement : 1).
- **`YAW_RIGHT_SIGN = 1` vérifié** : un yaw positif = droite réelle de l'utilisateur. L'aperçu vidéo est en miroir ; les flèches sont physiques (droite de l'écran = droite de l'utilisateur) et ne s'inversent pas en RTL.
- Une référence est capturée à chaque pose réussie (`right`, `left`, `look`), jamais sur `blink`.

### Voix
- Fichiers : `public/audio/{ar,fr,en}/{look,right,left,blink,success,retry}.{mp3|m4a|wav|ogg}` (recherche dans cet ordre). Pas de `speechSynthesis`.
- Fichier absent = silence, sans erreur (le serveur dev et Vercel renvoient `index.html` en 200 pour un fichier absent : on vérifie que le `content-type` commence par `audio/`).
- ✅ Arabe enregistré (m4a, iPhone). ⬜ Français et anglais à enregistrer.

## Décisions techniques à retenir
- **Front (1.2–1.3)** :
  - react-router **8.5.3** (mode data, `createBrowserRouter`) ; `RouterProvider` s'importe de `react-router/dom` (`react-router-dom` n'existe plus en v8). Routes dans `src/router.tsx` ; pages `/dev/*` en `lazy`.
  - Auth : `AuthProvider` (`src/auth/`) ; flux `implicit` par défaut de supabase-js → un lien d'e-mail ouvert sur un autre appareil fonctionne. Liens d'e-mail → `window.location.origin` (`/pro`, `/reset-password`). Le `#` vide laissé par supabase-js est retiré.
  - Erreurs Supabase Auth → messages traduits par `code` (`src/auth/errors.ts`), jamais le texte brut du serveur.
  - Textes avec variables : `<Template text values>` ; pluriels (6 formes en arabe) : `<Plural n forms>` avec `Intl.PluralRules(lang)`.
  - E-mails Auth envoyés via **SMTP Gmail** configuré par l'utilisateur dans Supabase (confirmation d'e-mail activée). `http://localhost:5173/**` et l'URL Vercel sont dans les Redirect URLs.
- **Base de données (001)** :
  - Ce projet Supabase n'accorde **aucun privilège** par défaut sur les nouvelles tables (et donnait `TRUNCATE` à anon/authenticated) → chaque migration doit contenir ses `grant` explicites ; `001` fait `revoke all` puis accorde exactement le nécessaire.
  - Fonctions d'aide et de trigger dans le schéma **`private`** (non exposé en RPC). Les RPC publiques (1.4+) iront dans `public`, en `security definer`, `set search_path = ''`.
  - `pharmacies.join_code` n'est lisible par personne côté client (privilèges de colonne) → le propriétaire le reçoit via RPC (`create_pharmacy` le renvoie ; prévoir `get_join_code`).
  - Aucune politique INSERT sur `pharmacies`, `pharmacy_members`, `attendance` : création uniquement par RPC (`create_pharmacy` doit insérer la pharmacie **et** la ligne membre `owner`/`active`).
  - `is_open` = au moins un pointage ouvert (`check_out_at is null`) ; `on_duty_today` = garde planifiée aujourd'hui (heure de Nouakchott). Limite : `on_duty_today` n'est recalculé qu'à un changement de planning/pointage → ajouter un rafraîchissement quotidien (pg_cron) en 4.1.
  - `availability` n'est réécrite que si `in_stock` change (pas d'événement Realtime inutile) ; supprimer une ligne d'`inventory` supprime la disponibilité.
  - Test RLS : bloc `do $$ … raise exception $$` (tout est annulé) avec `set local role anon|authenticated` + `request.jwt.claims`.
- Node v26 / npm 12 en local ; toutes les dépendances sont compatibles. Vercel : Node 24.x (ou 26.x si proposé).
- TypeScript 7 (installé par le modèle Vite) : `tsc -b` fonctionne.
- Tailwind 4 : `@theme static` (sinon les tokens non utilisés comme `warning` disparaissent) ; palette par défaut supprimée.
- Couleurs : `accent #3DBE8B` / `accent-soft #E8F7F1` pour sélection, survol, fonds, bordures, icônes ; texte sur accent = `fg` ; liens = `primary` + soulignés ; jamais d'accent pour un statut.
- Nombres : toujours via `src/components/Numbers.tsx`. L'arabe utilise la locale `fr-MR` (chiffres latins, `1 340`, `1 018,50`).
- i18n sans bibliothèque : `useI18n()` → `t.section.key`, dictionnaires typés (une clé manquante en fr/en casse le build).
- Supabase : `src/lib/supabase.ts` refuse une clé secrète ou `service_role`. Test de connexion sans table : `GET /auth/v1/settings` (200 = URL + clé OK, 401 = mauvaise clé).
- Vercel : les variables `VITE_*` sont injectées au build → **Redeploy** après tout changement. `vercel.json` réécrit toutes les routes vers `index.html` (les fichiers statiques sont servis d'abord).
- **`.vercelignore` (dans `web/`)** : ancrer chaque règle avec `/` (`/android`, `/assets`). Une règle nue (`assets`) supprime aussi `src/assets` → logo introuvable, tous les builds Vercel en échec de `4583828` à `61e9370` (corrigé `168addf`, 2026-12-21).
- MCP Supabase : `.mcp.json` (portée projet, `project_ref=rrvszizvxxmqemrpjgid`, `features=database,docs,debugging,development,functions`, sans `read_only` pour pouvoir appliquer les migrations), authentification OAuth, aucun secret dans le dépôt. Chaque appel d'outil reste soumis à l'approbation de l'utilisateur.
- **Pharmacies (002)** :
  - `quartier` = une des 9 moughataas (clé stable : `tevragh_zeina`, `ksar`, `teyarett`, `dar_naim`, `toujounine`, `sebkha`, `el_mina`, `arafat`, `riyad`), libellés dans les traductions.
  - Une seule pharmacie par personne (index unique sur `pharmacy_members.user_id`). `pharmacy_members` est dans Realtime.
  - Les RPC lèvent des clés d'erreur stables (`invalid_code`, `already_member`, `not_owner`…) traduites par le front (`src/pro/errors.ts`).
  - Les 6 alertes advisor « SECURITY DEFINER exécutable par authenticated » sont voulues (chaque RPC vérifie `auth.uid()`).
  - `002` n'apparaît pas dans `list_migrations` (appliqué à la main).
- **MCP** : le serveur Supabase demande une confirmation propre (elicitation) pour certaines migrations, refusée automatiquement dans VS Code → `&skip_elicitations=apply_migration` ajouté à l'URL de `.mcp.json` avec l'accord de l'utilisateur (l'approbation de Claude Code reste). Après un changement d'URL : recharger VS Code et se reconnecter (OAuth).
- **resolve-maps-link (1.5)** :
  - Les liens `maps.app.goo.gl` redirigent vers `google.com/maps/place/<PLUS CODE>+nom` **sans coordonnées** → décodage Open Location Code (codes courts complétés autour de Nouakchott 18.0858, -15.9785).
  - On ne suit que les redirections des hôtes `goo.gl` (5 max) ; jamais de récupération de pages Google Maps.
  - **Depuis 2026-12** le bouton « Partager » redirige vers `/maps/search/<lat>,+<lng>/…` (lu par le motif 4 de `extractCoordinates`). Si Google change encore : tracer le lien avec `expandUrl` (Node, `--experimental-strip-types`) et ajouter un cas dans `resolve.test.ts`.
  - `resolve.ts` est partagé avec le web (import relatif depuis `web/src/lib/mapsLink.ts`) : il ne doit importer **rien** (ni Deno, ni npm).
  - `verify_jwt` laisse passer la clé publishable (rôle `anon`) → la fonction exige elle-même `role = authenticated` (401 `sign_in_required`).
  - Vérifié : Pharmacie Paris → 18.1086875, -15.9802344 ; Pharmacie Al-Bur' → 18.0761125, -15.9552969.
- **Stock (003)** :
  - Écriture du stock **uniquement par RPC** (`revoke insert, update, delete on inventory`, `revoke insert on medicines`) ; chaque RPC vérifie `private.is_owner`. Les politiques RLS d'écriture de 001 restent en défense en profondeur.
  - Unicité du catalogue : `(lower(name), lower(form))`. Code-barres nettoyé (espaces retirés), unique.
  - `inventory` est dans Realtime (les membres voient les changements en direct ; RLS appliqué).
  - « Faible » = quantité ≤ `LOW_STOCK_THRESHOLD` (5, `src/pro/StockPanel.tsx`) ; « Épuisé » = 0.
  - Modèle de test SQL : fonction `pg_temp.test_NNN()` → bloc interne terminé par `raise exception 'test_rollback'`, résultats gardés dans des tableaux (non annulés), puis `select * from pg_temp.test_NNN()`.
- **Citoyen (1.7)** :
  - Tout est lu publiquement (pharmacies, `pharmacy_status`, `medicines`, `availability`) ; la recherche de médicament se fait dans le navigateur (catalogue petit) → pas de RPC `search_medicine`.
  - Fond de carte : tuiles **OpenStreetMap** standard + filtre CSS sur la seule couche de tuiles (`.basemap-muted` dans `index.css`) ; CARTO demandait une clé API. Attribution © OpenStreetMap obligatoire. Politique d'usage OSM : OK pour la démo, prévoir un fournisseur pour la production.
  - Marqueurs : `CircleMarker` (ouverte = `open`, fermée = gris `fg-muted`, sélection = anneau `accent`).
  - **Décision design** : une pharmacie **fermée** = gris `fg-muted` + icône (pas rouge) ; le rouge `closed` est réservé à « Indisponible » et « Épuisé » (règle ajoutée à `CLAUDE.md`).
  - Realtime : les événements DELETE ne sont pas filtrables → écoutés sans filtre puis comparés côté client.
- **Visage (004, WIP)** :
  - Empreintes dans `private.face_embeddings` (pas `public`) : inaccessibles à l'API, RLS sans politique, aucun privilège client. Comparaison uniquement dans `private.verify_presence` (security definer).
  - Seuil = `private.face_match_threshold()` (0,65). Max 10 références par personne.
  - `check_out` exige aussi la distance (demandé) : risque qu'un oubli laisse la pharmacie « ouverte » → prévoir une clôture par le propriétaire ou exempter le départ (à décider).
  - Front : `src/face/` (partagé avec `/dev/face`), `useFaceSession('enroll' | 'verify')` ; pages `/pro/face` et `/pro/clock` chargées à la demande (Human hors du bundle principal). La distance est pré-vérifiée côté client (indication seulement), le serveur recalcule.
  - Le laptop n'a pas de caméra (`/dev/video*` absent) → tests visage sur téléphone via Vercel.
- **Diagnostic visage mobile (2026-12-09)** : sur téléphone, toutes les épreuves expiraient (cadre visible, mouvement jamais accepté). Changements : `YAW_TURN_DEG` 20 → **15**, `HOLD_FRAMES` 3 → **2**, `CHALLENGE_TIMEOUT_MS` 5 s → **8 s** ; clignement retiré de l'enregistrement (gardé au pointage) ; images de suivi réduites à **360 px sur le petit côté** (au lieu de 320 px de large) ; caméra sans contrainte de hauteur, cadre qui suit l'orientation (portrait). Panneau `?debug=1` sur `/pro/face` et `/pro/clock` (backend, FPS, tailles, yaw, œil, défi, dernière erreur) ; `?backend=humangl|wasm|cpu` pour essayer un autre moteur.
- **005** : `check_out` n'exige plus la distance (le visage reste exigé) → `private.verify_face`. `check_in` inchangé.
- **Vente (006)** : codes-barres normalisés (espaces retirés ; GS1 `01`+GTIN-14 → EAN-13 côté client, `src/sell/scan.ts`). Le code-barres est partagé dans le catalogue : l'associer sert à toutes les pharmacies ; un médicament qui a déjà un code ne peut pas en changer (`medicine_has_barcode`). Pas encore de journal des ventes.
- **Démo (008)** : propriétaire technique `00000000-0000-4000-8000-00000000d3a0` (banni, sans mot de passe). Statut écrit directement (reste tel quel : aucun pointage dans ces pharmacies). Stock déterministe (hash nom pharmacie + médicament). Script ré-exécutable. Suppression : `delete from public.pharmacies where owner_id = '00000000-0000-4000-8000-00000000d3a0';`
- **Informations pharmacie (012)** : toute écriture sur `pharmacies` passe désormais par une RPC (`update_pharmacy`, `set_pharmacy_settings`) ; la politique RLS « owner update » de 001 reste en défense en profondeur. Changer la localisation change aussi le point de référence du pointage.
- **Écran de choix du rôle** : carte de Nouakchott fixe en fond (`BackdropMap` : sans marqueurs, contrôles ni interaction ; tuiles `.basemap-muted` + `.basemap-faint` opacité 0,22 ; attribution OSM à pleine opacité et cliquable). Aucun texte n'est posé sur la carte : le titre et les deux cartes sont sur des surfaces blanches (contrastes sur blanc : fg 17,1:1, fg-muted 6,4:1, open 5,4:1, primary 8,2:1).
- **Résumé /pro (011)** : un employé ne lit que ses propres pointages (RLS) → le nombre de présents vient de `present_count`. Le propriétaire reçoit tous les événements `attendance` (temps réel exact) ; l'employé recharge sur ses propres événements, sur les changements de `pharmacy_status` (ouverte ↔ fermée) et toutes les 30 s. Le nombre n'est pas ajouté à `pharmacy_status` pour ne pas rendre public l'effectif présent.
- **Identité visuelle** : logo = croix de pharmacie à traits arrondis (`accent`) dans un carré `primary` à coins de 8 px, sans dégradé. `src/components/Logo.tsx` (rayon fixe 8 px quelle que soit la taille ; en-tête 28 px, premier écran 56 px), `public/favicon.svg`, `public/apple-touch-icon.png` 180 px (carré plein, iOS arrondit lui-même) généré par `npm run icons` (`scripts/make-icons.mjs`, sans dépendance).
- **Vente (010)** : l'écran de vente appelle toujours `sell_medicine` avec `p_medicine_id` (le médicament est déjà identifié, par code-barres ou par nom) ; le chemin par code-barres reste côté serveur. L'ancienne signature à 3 paramètres est supprimée (une seule fonction, pas de surcharge ambiguë pour PostgREST).
- **Import (009)** :
  - Lecture dans le navigateur, bibliothèques chargées à la demande. `xlsx` (SheetJS) écarté : la version npm (0.18.5) n'est plus maintenue et a des failles connues. `write-excel-file` écarté (faille npm audit via `archiver-node`) → le modèle est un xlsx minimal écrit à la main + `fflate` (colonne code-barres au format texte, feuille RTL en arabe).
  - En-têtes reconnus en ar / fr / en (sans accents ni casse) ; CSV : UTF-8 puis Windows-1256 ; séparateur deviné (`,` `;` tabulation).
  - Correspondance identique client / serveur : code-barres d'abord, puis nom + forme (casse et espaces ignorés) ; un médicament trouvé par nom sans code-barres reçoit celui du fichier ; un autre code-barres = `barcode_conflict` ; même médicament deux fois = `duplicate_row`.
  - Les lignes en erreur ne sont pas envoyées ; le serveur revalide tout et refuse l'ensemble à la moindre erreur (détail `row N` → ligne du fichier affichée). Max 2000 lignes, quantité ≤ 100 000 (aussi après addition).
  - Le rechargement temps réel du stock est regroupé (400 ms) : un import envoie un événement par ligne.
  - Limite connue : le catalogue est lu en une requête (max 1000 lignes côté API) ; au-delà, l'aperçu peut annoncer « nouveau » un médicament que le serveur retrouvera (sans conséquence sur le résultat).
- **Attention déploiement (013)** : `/m/:id` et `/p/:id` lisent `availability.level` et `get_medicine_availability` → coller 013 **avant** de déployer v2.3.
- **Attention déploiement** : le front lit `pharmacies.is_demo` → coller 008 **avant** (ou juste après) le déploiement Vercel, sinon la carte citoyen échoue (colonne inconnue).
- Dates longues : locale `ar-MR-u-nu-latn` en arabe (« الخميس، 10 دجمبر », mois mauritaniens, chiffres latins), composant `<DateText>`.

## Superviseur : double vérification et urgence (035)
- Compte : `dawai.mrapp@gmail.com`, créé dans Authentication → Add user ; rendu superviseur par `supabase/manual/make_admin.sql` (requête de vérification incluse).
- Activer le TOTP : Supabase → Authentication → MFA : « TOTP » doit être activé (c'est le cas par défaut).
- Premier accès : `/admin` → connexion → bandeau « اربط تطبيق المصادقة » → `/admin/security` → scanner le QR → saisir le code. Ensuite chaque connexion demande le code ; les fonctions superviseur du serveur refusent toute session sans `aal2`.
- **Urgence (téléphone perdu)** : dans le SQL Editor, retirer le second facteur, puis se reconnecter par mot de passe et lier une nouvelle application :
  ```sql
  delete from auth.mfa_factors
  where user_id = (select id from auth.users where email = 'dawai.mrapp@gmail.com');
  ```
  Vérifier : `select count(*) from auth.mfa_factors where user_id = (select id from auth.users where email = 'dawai.mrapp@gmail.com');` → 0.
- Perte du mot de passe : « mot de passe oublié » (e-mail) ou, depuis Authentication → Users, envoyer un lien de réinitialisation.

## Correctif : réinitialisation du mot de passe (2026-12-23, `e62a420`)
- Causes : (1) compte superviseur avec TOTP → `updateUser({password})` refusé en `aal1` (`insufficient_aal`), affiché « erreur inconnue » ; (2) les erreurs du lien (`#error_code=otp_expired`) étaient ignorées ; (3) aucun retour vers l'app Android.
- `/reset-password` accepte `?token_hash=…` (le jeton n'est consommé qu'à l'appui du bouton « Continuer » : les scanners d'e-mail ne le brûlent plus) et l'ancien lien `#access_token` (inchangé).
- `insufficient_aal` → saisie du code TOTP (`MfaChallenge`), puis enregistrement ; le compte avec MFA est déconnecté et renvoyé vers `/admin` (code redemandé à la connexion).
- Android : schéma `dawai://open/<chemin>` (AndroidManifest + `appUrlOpen`) ; bouton « Ouvrir l'application » après succès (nécessite un nouvel APK).
- **Action Supabase (recommandée)** : Authentication → Emails → Templates → Reset Password : lien `{{ .RedirectTo }}?token_hash={{ .TokenHash }}&type=recovery`. Site URL / Redirect URLs : inchangées (vérifiées).
- Pas de migration SQL.

## Session 2026-12-23 (037–039, voix, nettoyage) — état
- ✅ **Voix (d + f)** `bf7222b`, poussé : `web/src/lib/guide.ts` (fichier `/audio/guide/{lang}/{key}.mp3` → speechSynthesis → texte), `face/guidance.ts` (position, taille, lumière, nombre de visages), scanner (rapprochez / stabilisez / lu), bouton muet (localStorage), vibration au succès, Service Worker garde `/audio/guide/` (cache `dawai-guide-v1`), ligne de crédit dans la feuille des réglages. Plus aucun `.m4a` dans git, `dist` ni `android/assets`. `blink` = speechSynthesis puis texte.
- ✅ **037_viewer_multi_pharmacy** (local, test 25/25) : rôle `viewer`, `private.assert_can_write` (garde unique), plusieurs pharmacies par compte (index « une pharmacie » supprimé), rôle choisi à l'invitation (`invite_by_phone`/`add_worker_by_email`/`approve_member` + `p_role`), `set_member_role`, `check_in/out(…, p_pharmacy_id)`, `my_pharmacies`, `my_pharmacies_summary`, notifications (pas de réservations au viewer, `pharmacy_id` dans les args).
- ✅ **038_subscription_lock** (local, test 22/22) : états none/trial/active/grace/expired/suspended, `private.pharmacy_has_paid_access` (verrou unique, fonctions + RLS), `grace_days` = 7, `trial_days` remis à 0, lecture d'export toujours permise au propriétaire, montant seulement au propriétaire. **Tous les anciens tests commencent maintenant par `trial_days = 90`** ; test 023 adapté.
- ✅ **039_admin_pharmacies** (local, test 21/21) : `admin_pharmacies` (filtres, recherche, inscriptions inachevées), `admin_grant_trial/activate/suspend/unsuspend/set_test`, `admin_account`, `admin_dashboard`, journal avec motif.
- ✅ **supabase/manual/cleanup_launch.sql** (3 sections), testé sur données factices, non exécuté.
- ✅ Web partie 1 (local, **ne pas pousser avant 037+038**) : couche de données + `useMembershipState` multi-pharmacies.
- ⏳ **Reste (web)** : sélecteur de pharmacies + badge « مراقب – عرض فقط » + masquer les boutons d'écriture ; page « ملخص صيدلياتي » ; écran verrouillé + bouton « اشترك » + bandeau de grâce + message membre sans montant ; choix du rôle dans l'invitation et changement de rôle ; pages `/admin/pharmacies`, compte, tableau de bord ; textes ar/fr/en ; `/pro/create` pour une 2ᵉ pharmacie ; ouverture d'une notification → bonne pharmacie. Export Excel : lectures permises au propriétaire déjà côté serveur.
- Tests locaux : PGlite 0.3.16 (PG 17) dans le scratchpad ; 004/005/017 plantent (bug `vector`, connu).

### 2026-12-23 — web UI for 037–039 (unpushed until migrations are pasted)
- Done: role-aware shell (viewer badge, hidden write actions), pharmacy switcher, `/pro/overview`, add/join another pharmacy (`/pro/create?new=1`, `/pro/join?another=1`), AccessGate lock + grace/suspended banner, notification tap switches pharmacy, admin dashboard (`/admin`), `/admin/pharmacies`, `/admin/accounts/:id`.
- Push order: paste 037 → test (25 rows); paste 038 → test (22); paste 039 → test (21); re-run 015 (117), 023 (52), 031 (18), 035 (17) and face tests 004 (32), 005 (9), 017 (29); THEN push the web code.

### 2026-12-24 — 040 group dashboard (viewer / multi-pharmacy owner) — local, **not pushed**
- **040_group_dashboard** (local PGlite 0.3.16 / PG 17, 001–040 replayed, test **39/39**; 037 25/25, 038 22/22, 039 21/21, 036 21/21, 027 34/34, 023 52/52, 034 55/55; 015 anonymous guard **120** = 117 + 3 new public functions; 037 test list of read-only functions extended with the 3 new names):
  - `pharmacy_transactions(pharmacy, from, to, seller, query, limit ≤ 500, offset)` : read-only log, newest first, `total_count`; any active member of a pharmacy with paid access (`assert_paid_member`, even the owner is refused when locked); cost / profit only where `can_see_profit` (owner, viewer) — a worker gets nulls. Collected reservations are in it (`source = 'reservation'`).
  - `pharmacy_sellers(pharmacy, from, to)` (seller filter, from `sales_hourly`).
  - `pharmacies_group_summary(from, to)` : one row per active pharmacy of the account; no paid access = state only, every figure null; money only for owner / viewer; sorted by profit.
  - `my_pharmacies_summary` replaced: + `state`, `has_access`; locked pharmacy returns no figure.
- Web: `/pro/overview` = group dashboard (period, group total, comparison chart, ranking by profit, per-pharmacy cards, Excel export); `/pro/transactions` (period, seller, medicine, paging, Excel export; worker sees no purchase price / profit); viewer sees the stats card on `/pro` and « الإحصائيات » + « سجل المعاملات » in the side menu; no face button for a viewer; pharmacy switcher contrast fixed (dark select + explicit option colours); shared `pro/period.tsx`.
- Push order: paste 037 → 038 → 039 → **040**, run each test, re-run 015 (**120**) and 037; THEN push the web code.

### 2026-12-24 — 041 worker sees only his own sales — local, **not pushed** (waiting for 041 to be pasted + tested)
- Decision: in the transactions log a worker reads only the sales he made; owner and viewer read all.
- **041_worker_own_sales** (create or replace of `private.pharmacy_transactions` and `private.pharmacy_sellers`; grants kept): for a non-owner/viewer the seller filter is forced to `auth.uid()` (a `p_seller` of someone else returns nothing of theirs); the seller list is himself only. Test `supabase/tests/041_worker_own_sales_test.sql` (not run locally: PGlite harness no longer available — expected all rows « نجح »).
- Side effect: in `040_group_dashboard_test.sql` the row « worker: reads the 2 transactions… » now returns 1 (his own) once 041 is pasted — expected.
- Web: seller filter hidden for a worker + note « مبيعاتك أنت فقط » (ar/fr/en `transactions.ownOnly`).
- `MedicineSuggestBox` overlapping lines: already fixed in `237b08d` (same box used by « add from reference »).
- Push order: paste 041 → run its test → THEN push.

### 2026-12-24 — 043 worker enters the sale price on receiving; linked price fields — local, **not pushed** (waiting for 043 to be pasted + tested)
- **043_worker_sets_sale_price_on_receive** (patches the live `public.add_stock_batch` like 037/038: removes the `not_owner` check on `p_sale_price`; write guard, paid lock, validation unchanged). Test `supabase/tests/043_worker_sets_sale_price_on_receive_test.sql` (not run locally — no PGlite harness this session; expected all rows « نجح »). The server already saved a given sale price as the pharmacy's price (`receive_batch`).
- Side effect: in `036_purchase_cost_profit_test.sql` the row « worker receives a batch… » expected `not_owner` for a worker's sale price; after 043 it returns `no error / invalid_cost / invalid_cost / not_member` and batch B = 11 boxes (test now passes price 30 = unchanged, so later rows keep their numbers) — test updated, not re-run locally.
- Web: new `pro/PriceTrio.tsx` replaces `CostField` (purchase price · sale price · profit %, any two work out the third; a worker has no % field, no profit). Used in « add batch » (sale price pre-filled with the current one; confirm « سيتغير سعر البيع من X إلى Y » when it changes, also in edit-price), « add from catalog », « new medicine », sell-page add form, and the edit-price / « أكمل الأسعار » sheet (purchase price and % there are a calculator only: just the sale price is saved). The batch form is hidden from a viewer. Note « سعر البيع يظهر للمواطنين ».
- Push order: paste 043 → run its test → THEN push.

## État validé — 037 → 043 (2026-12-24)
Tout est collé dans Supabase, testé (toutes les lignes « نجح »), le code est poussé sur `v2`, et le tout a été essayé à la main par l'utilisateur : superviseur, verrou d'abonnement, rôle observateur, plusieurs pharmacies, journal des transactions, prix, voix.

| Migration | Contenu | Collée | Test SQL |
|---|---|---|---|
| 037_viewer_multi_pharmacy | rôle `viewer`, plusieurs pharmacies par compte, `assert_can_write`, `set_member_role`, `my_pharmacies(_summary)` | ✅ | ✅ (25) |
| 038_subscription_lock | états d'abonnement, `pharmacy_has_paid_access` (verrou unique), grâce 7 j | ✅ | ✅ (22) |
| 039_admin_pharmacies | fonctions superviseur (`admin_pharmacies`, essai / activation / suspension, tableau de bord, journal) | ✅ | ✅ (21) |
| 040_group_dashboard | `pharmacy_transactions`, `pharmacy_sellers`, `pharmacies_group_summary` | ✅ | ✅ (39) |
| 041_worker_own_sales | l'employé ne lit que ses propres ventes | ✅ | ✅ |
| 042_viewer_no_reservations | l'observateur ne lit aucune ligne de réservation (RLS) | ✅ | ✅ |
| 043_worker_sets_sale_price_on_receive | l'employé peut saisir le prix de vente à la réception d'un lot | ✅ | ✅ ; test 036 mis à jour (`0043786`) |

- Web (poussé) : interface observateur, sélecteur de pharmacies, `/pro/overview`, `/pro/transactions`, écran verrouillé + bandeau de grâce, pages admin, voix (`guide.ts`), `PriceTrio` (prix d'achat · prix de vente · marge %, liés ; confirmation si le prix de vente change ; pas de marge pour l'employé).
- Tests de non-régression à garder : 015 (120), 023, 031, 035, 036, 037, et tests visage 004 / 005 / 017.
- Plus de migration en attente de collage.

### 2026-12-24 — 044 the viewer is a separate account kind — local, **not pushed** (waiting for 044 to be pasted + tested)
- **044_viewer_account**: `profiles.account_kind` (pharmacist|viewer, chosen at sign-up, only the supervisor changes it); viewer ↔ pharmacy links in `private.viewer_links` (pending/active, both sides must agree, log in `viewer_link_log`); the `viewer` team role is gone (team = owner/worker; `set_member_role` dropped); triggers keep the two kinds apart (a viewer cannot own/join/write; a pharmacist cannot be linked). Existing `viewer` memberships are migrated (pure viewers become viewer accounts; an account that is also owner/worker elsewhere stays a pharmacist and only loses the viewer row) — the migration ends with a report select. Daily summary: `private.queue_viewer_daily()` (cron line to run by hand, see end of the file).
- Tests (local PGlite): 044 = 61 rows; 015 = 132 (was 120); 037 = 25; 038 = 22; 039 = 22; 040 = 39; 041 = 10; 042 = 5; 043 = 5; 034 = 55 (first row was stale since 043, fixed); 036 = 21.
- Web: viewer has its own shell (`pro/ViewerShell.tsx`, picked by `ProShell` from `useAccountKind`), pages `/pro/links`, `/pro/pharmacy`, summary on `/pro`, viewer settings; owner `ViewerLinksPanel` on the Team page; sign-up has a kind selector (`/signup?as=viewer`), start buttons « I'm a pharmacist / viewer »; admin `/admin/accounts` + kind and links on the account page + viewers tile; push kinds `viewer_request|viewer_invite|pharmacy_suspended|viewer_daily` (`send-push`, local test passes).
- **Co-owner (added inside 044, same file)**: roles owner / co_owner / worker; `private.is_pharmacy_manager` (owner or co-owner) replaces every « owner only » check (`private.is_owner` is now an alias of it), `private.is_primary_owner` guards the reserved operations (delete pharmacy, transfer ownership with both sides confirming, invite / promote / demote / remove a co-owner). Journal `private.ownership_log`. Test `supabase/tests/044_co_owner_test.sql` = 46 rows; 015 now **138**. Web: `OwnershipPanel`, co-owner badge, `isManagerRole()`.
- Push order: paste 044 → run `044_viewer_account_test.sql` (61) and `044_co_owner_test.sql` (46) + re-run 037–043, 015 (138), 034, 036 → THEN push the web code (the new web calls RPCs that exist only after 044).

## 045 — قاموس الباركود المشترك (محلي، لم يُدفع)
- الهجرة والاختبار (46) والواجهة و`/admin/barcodes` جاهزة؛ ملف BDPM (91 رابطاً) في `supabase/manual/`. التقرير: `docs/REPORT-045-barcodes.md`.
- ترتيب الدفع: لصق 044 ← اختباراته ← لصق 045 ← اختباره ← (اختياري) BDPM ← push.

## 046 — مزامنة مخزون BGTE وقاعدة الهامش (محلي، لم يُدفع)
- الهجرة `046_bgte_sync.sql` + اختبار (**89 صفاً**) + واجهة `/pro/stock/bgte` و`/admin/pharmacies/:id/bgte` و`/admin/unregistered` + `PricingPanel` + قاعدة `PriceTrio`. التقرير: `docs/REPORT-046-bgte.md`.
- التصميم النهائي: لا أسئلة للصيدلاني (معاينة بأعداد ثم تطبيق)؛ المطابَق بثقة يُربط بالمرجع، والباقي **منتج خاص بالصيدلية** مخفي عن المواطن حتى يراجعه المشرف (ربط / مستحضر / غير مسجّل). سعر البيع دائماً سعر الصيدلية، وPump من سعر الشراء، وقاعدة التسعير مع «أعد الحساب» وسجل.
- التحليل الجاف: من 2083 صنفاً بالمخزون، 355 مربوط و1728 منتج خاص.
- ترتيب الدفع: لصق 046 ← اختباره (89) ← إعادة 015 (**160**) و037 وبقية اختبارات عدم الانحدار ← push. (صفحة الخصوصية وسكربت التنظيف مدفوعان.)
- xls القديم غير مدعوم (يُطلب حفظه xlsx). `private_data/` في `.gitignore`.

## 047 — المنتجات الخاصة ظاهرة فوراً، «مستبعد»، استبعاد لكل صيدلية (ملصقة ومختبرة: 047=32، 046=89، 015=162؛ الكود مدفوع)
- الهجرة `047_visible_products_exclusions.sql` + اختبار (**32 صفاً**) + `/admin/pharmacies/:id/items` وتبويب «مستبعدة». التقرير: `docs/REPORT-047-visible-exclusions.md`.
- 046 كانت ملصقة ومدفوعة (الكود). قرار 047: لا مراجعة قبل الظهور؛ `unregistered` ← `excluded` مع «إلغاء الاستبعاد»؛ استبعاد صنف في صيدلية واحدة يزيل صف التوفر العام عندها فقط.
- ترتيب الدفع: لصق 047 ← اختباره (32) ← إعادة 046 (89) و015 (**162**) ← push.

## 048 — `where true` لتحديثات الصف الواحد (safeupdate) ✅ ملصقة ومختبرة (7 صفوف نجحت)
- في الإنتاج عُدّلت يدوياً `public.admin_set_payment_settings` (خطأ 21000: UPDATE requires a WHERE clause). الهجرة `048_safeupdate_where.sql` تطابقها وتصلح `private.admin_set_pricing` (046) — الدالة الوحيدة الأخرى. الفحص على 001–047: بقية الأوامر بلا WHERE هي خطوات هجرة علوية منفَّذة (020، 035، 038) وليست دوال؛ لا DELETE بلا WHERE.
- الاختبار: `supabase/tests/048_safeupdate_where_test.sql` (7 صفوف متوقعة «نجح»). ملصقة ومختبرة ثم مدفوعة.

## 049 — ملاحظات أول صيدلية حقيقية ✅ ملصقة ومختبرة ومدفوعة
- الهجرة `049_import_registry_account.sql` + اختبار (**24 صفاً**). التقرير: `docs/REPORT-049-import.md`.
- مستورد واحد لكل الملفات (`/pro/stock/import`)، تاريخ الانتهاء اختياري، اعتماد/تفريغ المرجع، حذف الحساب و`/delete-account`.
- مرجع `suivistock.xlsx`: 42 تالف، 53 مدموجة، 6480 صنفاً، 2070 في المخزون، 23 باركوداً تالفاً، 4 سالبة.
- لُصقت ونجح اختبارها (24) والاختبارات المتأثرة، ثم دُفعت. عدد صفوف 017 لم يُذكر بعد.
- معلّق: البند 9 (السعر «10 أوقية») بانتظار نتيجة استعلامات المستخدم.

## 050 — سلة البيع، الدفع المختلط، الصندوق، التراجع عن الاستيراد — محلي، **لم يُدفع** (بانتظار لصق 050 واختبارها)
- الهجرة `050_cart_payments_cash.sql` + اختبار (**41 صفاً**). التقرير: `docs/REPORT-050-sales.md`.
- الواجهة: سلة `/pro/sell` (تعمل دون اتصال)، إعدادات البيع، السجل حسب البيعة، `/pro/cash`، زر التراجع، قراءة المبالغ «10.000».
- ترتيب الدفع: لصق 050 ← اختباره (41) ← 037 (25) و015 (**177**) و029 (27) و017 ← push.
- لم تُجرَّب الشاشات في المتصفح.

## 050 ✅ — لُصقت ونجحت (050=41، 037=25، 015=177، 029=27، 017 كلها) ودُفعت (2026-12-26)

## 051 ✅ — أسماء GTI (القلب، بلا اسم، تصحيح المستورد) — لُصقت ونجحت (051=16، 046=89، 047=31، 049=24، 015=179، 037=25، 017 كلها) ودُفعت (2026-12-26)
- الهجرة `051_import_names.sql` + اختبار (**16 صفاً**). التقرير: `docs/REPORT-051-names.md`.
- حالة `unnamed` في `private.private_products` (مخفي عن المواطن)؛ `stock_unnamed`، `name_item`؛ غلافا `bgte_match` و`bgte_sync_chunk` يصحّحان المستورد سابقاً.
- مرجع `suivistock.xlsx`: 76 مقلوباً، 6478 صنفاً، 2070 في المخزون، 298 بلا اسم (7 في المخزون).
- ⏳ تجربة المستخدم على الملف الحقيقي (إعادة رفع `suivistock.xlsx`).
- لم تُجرَّب الشاشات في المتصفح.

## 2026-12-26 — بعد 051 (واجهة فقط، مدفوعة)
- قرار المستخدم: **المرجع الوطني مساعد خفي**. لا شارة ولا نص عنه في واجهات الصيدلي والمراقب والمواطن؛ المعلومة تبقى في القاعدة (الربط، المنتج الخاص) وتظهر في `/admin` فقط (لا تُحذف: تقارير لاحقاً). معاينة الاستيراد: أصناف، في المخزون، مقلوبة، بلا اسم، بلا سعر (+ ما سيصير 0 وتحذيرات القراءة إن وجدت).
- زر التراجع يظهر فقط لرفع قابل للتراجع (بعد `2026-12-26T12:44:11Z` وخلال 24 ساعة)، ويعرض سبب الفشل.
- **مفتوح:** رمز الخطأ الذي ظهر للمستخدم غير معروف. التراجع عن 6478 صنفاً يستغرق 5.9 ث محلياً، ومهلة Supabase قد تقطعه (غير مؤكد). إن ظهرت رسالة المهلة: هجرة صغيرة `alter function public.undo_last_import(uuid, uuid) set statement_timeout = '60s'`.

## 2026-12-26 — صفحة البيع `/pro/sell` (واجهة فقط، مدفوعة)
- خانة واحدة (اسم أو باركود) بإطار teal (52px، خط 16px) وزر الكاميرا داخلها، في شريط sticky؛ النتائج قائمة منسدلة؛ تُفرَّغ ويعود المؤشر بعد كل إضافة.
- الكاميرا لم تعد تفتح تلقائياً (بزر داخل الخانة). شريط سفلي على الهاتف (العدد، الإجمالي، «الدفع»). اختصارات «/» وF2 وF9.
- منطق السلة والدفع لم يتغير. جُرّبت في Chromium ‏(375 و1280) ببيانات وهمية، دون اتصال بالقاعدة. لم تُجرَّب على هاتف حقيقي (لوحة المفاتيح) ولا الكاميرا.

## 052 ✅ — تغيير وسيلة الدفع لبيع تمّ — لُصقت ونجحت (052=24) ودُفعت (`19d8a3c`)
- الهجرة `052_change_payment.sql` + اختبار (**24 صفاً**): RPC `change_sale_payments`، سجل `private.payment_changes`، `sale_tickets.recorded_at`، حقول `can_change_payment` / `day_closed` / `payment_changes` في `sale_tickets`.
- على يوم مُقفل: `expected` يتحرك في الإقفالات التي حسبت البيع (المعدود لا يتغير؛ وسيلة لم تُعدّ تُضاف بمعدود 0). الوسائل المعروضة: المفعّلة في الصيدلية + التي على البيع.
- محلياً (PGlite): 052=24، 015=**180**، 050=41، 037=25، 046=89، 029/049/044/041/042/027/036/040/051 نجحت. 017 يتعطل محلياً (خلل vector المعروف). 046 يفشل إن شُغّل بعد اختبارات أخرى في نفس الجلسة (بدون 052 أيضاً).
- الواجهة: زر في `/pro/transactions` يفتح `PaymentStep` في ورقة سفلية. جُرّبت في Chromium 375px ببيانات وهمية.
- ترتيب الدفع: لصق 052 ← اختباره (24) ← 050 (41)، 037 (25)، 015 (180) ← تأكيد المستخدم ← push.

## 053 ✅ — الوسائل الإلكترونية في الإقفال — لُصقت ونجحت (053=9، 052=24، 050=41، 015=180) ودُفعت
- قرار المستخدم: في الإقفال معدود الوسائل الإلكترونية = متوقعها تلقائياً إلا إن كُتب مبلغ آخر؛ الكاش يُعدّ يدوياً. تصحيح الدفع لا يُظهر فرقاً وهمياً.
- الهجرة `053_close_electronic_auto.sql` (عمود `typed`، `close_cash`، ترقيع `change_sale_payments` و`cash_day` بـ`changed_ids`، إصلاح الإقفالات السابقة) + اختبار (**9 صفوف**). اختبارا 050 و052 عُدّلا (صف لكل منهما).
- الواجهة: الحقول الإلكترونية اختيارية، «عُدّلت بعده N عملية» مع رابط `/pro/transactions?…&ids=`.
- محلياً: 053=9، 052=24، 050=41، 037=25، 015=180. ترتيب: لصق 053 ← اختباره ← 052 (24)، 050 (41)، 015 (180) ← push.


### 2026-12-26 — الصندوق والسجل (واجهة فقط، بلا هجرة)
- `/pro/cash`: فلتر الفترة + بطاقة ملخص بشرائح وسائل الدفع + زر «عرض المعاملات» (بنفس الفترة) + الإقفال عند اختيار يوم واحد فقط (للقراءة فقط إن كان أقدم من 31 يوماً). حُذفت قائمة الفترات و«يومي/شهري» وتصدير الملخص.
- `/pro/transactions`: البطاقات كما هي، مع فاصل لكل يوم (العدد، الإجمالي، Excel) وزر Excel للفترة أعلى القائمة؛ ورقتان «المعاملات» و«الأدوية» (`web/src/pro/sales/export.ts`).
- البناء ناجح؛ لم يُختبر في المتصفح بحساب حقيقي بعد.

### 2026-12-26 — 054 إجماليات السجل من الخادم — محلي، **لم يُدفع** (بانتظار لصق 054 واختباره وتأكيد المستخدم)
- `054_sales_log_totals.sql`: `sales_log_totals(pharmacy, from, to, seller, query, ids)` للقراءة فقط (الفترة، كل يوم، وسائل الدفع، بيع/حجوزات، خصومات، ربح = null للعامل). اختبار 13 صفاً. 037 أضيف إليه اسم الدالة. 015 = 181.
- الواجهة: شريط ملخص أعلى `/pro/transactions` وإجماليات الأيام من الدالة.
- محلياً: 054=13، 015=181، 037=25، 050=41، 052=24، 053=9. ترتيب: لصق 054 ← اختباره (13) ← 037 (25) و015 (181) ← push.

### 2026-12-26 — 054 ✅ لُصقت ونجحت (054=13، 037=25، 015=181) ودُفعت (`430e959`)

### 2026-12-26 — 055 «هذا الدواء وحده» ✅ لُصقت ونجحت (055=12، 054=13، 037=25) ودُفعت
- `055_sales_log_matched.sql`: `sales_log_totals` تعيد أيضاً `matched` (عدد الأدوية المطابقة، العلب، المبلغ، الربح = null للعامل) عند البحث باسم دواء؛ الإجماليات لا تتغير. اختبار 12 صفاً.
- الواجهة: سطر في شريط ملخص `/pro/transactions`. Excel دون تغيير (ورقة «الأدوية» تكفي).
- محلياً: 055=12، 054=13، 037=25، 015=181. لم تُجرَّب الشاشة في المتصفح. ترتيب: لصق 055 ← اختباره (12) ← 054 (13) ← push.

### 2026-12-26 — 056–058: الموردون والمشتريات والتعرّف بالباركود — محلي، **لم يُدفع** (بانتظار اللصق وتأكيد المستخدم)
- التفاصيل وترتيب اللصق والحدود: `docs/REPORT-purchases.md`.
- `056_suppliers_purchases.sql` (اختبار 37)، `057_supplier_debts_returns.sql` (20)، `058_barcode_reference.sql` (18)، ثم مرجع BDPM: `supabase/manual/bdpm_reference_part1..5.sql` (20925 رمزاً، يولّدها `scripts/make_bdpm_reference.py`)، وEdge Function `lookup-product` (Open Beauty Facts).
- اختبار 037 عُدّل (دوال القراءة الجديدة، يبقى 25). 015 يصير 193 بعد 056، ثم 197 بعد 057، ثم 199 بعد 058.
- الواجهة: `/pro/suppliers`، `/pro/purchases`، `/pro/purchases/:id`؛ PriceTrio بخانتي الإجمالي؛ استيراد فاتورة المورد؛ «اسم من مرجع» في التعرّف على الباركود؛ تنبيه الاستحقاق، إحصائيات المشتريات، نقد الموردين في الصندوق.

### 2026-12-26 — 059 «البيع داخل الصيدلية فقط» — محلي، **لم يُدفع** (بانتظار لصق 059 بعد 056–058 وتأكيد المستخدم)
- `059_sale_location.sql` (اختبار 33): إعداد لكل صيدلية (مطفأ، 50–300 م)، أجهزة معتمدة، `private.sale_locations` (موقع كل بيع ومحاولات التزييف). التواقيع القديمة (`sell_cart`، `mark_reservation_collected`، `sell_medicine`) باقية وتخضع للقاعدة؛ الواجهة تستدعي `sell_cart_here` و`mark_reservation_collected_here`. البيع دون اتصال لا يُرفض بل يُعلَّم.
- 015 يصير 209 (كان 199 بعد 058)؛ لا يتغير غيره.
- الواجهة: صفحة البيع، تسليم الحجز، `SaleLocationPanel` في الإعدادات، علامة في سجل المعاملات؛ إضافة أندرويد `DawaiLocation` (لم تُترجم محلياً).
- التفاصيل والحدود: `docs/REPORT-sale-location.md`. ملاحظة: استعلام التواقيع في `015_clock_wrappers` يجد فروقاً سابقة لـ059 (`sell_cart`، `get_pricing_rules`، `admin_*`).

### 2026-12-26 — 056–059 ✅ لُصقت ونجحت (BDPM 20925، 059=33، 015=209) ودُفعت (`a5a4b27`)
### 2026-12-26 — 060 رقم داخلي لفاتورة المورد ✅ لُصقت ونجحت (060=7، 015=210) ودُفعت
- `060_internal_invoice_ref.sql`: `next_invoice_ref(pharmacy)` → `INT-<سنة>-0001` لكل صيدلية، يتخطى رقماً كُتب يدوياً؛ رقم مسودة محذوفة لا يُعاد. اختبار 7. 015 يصير 210.
- الواجهة: زر «بلا رقم» تحت خانة رقم الفاتورة.
- ⏳ نشر Edge Function `lookup-product` من اللوحة (المستخدم).

### 2026-12-26 — 061 قاعدة الهامش، المورد وكشف الحساب، خصم السطر، المرجع، صور الفاتورة — محلي، **لم يُدفع** (بانتظار لصق 061 وتأكيد المستخدم)
- `061_supplier_statement_invoice_details.sql` (اختبار 37). 015 يصير 212. عُدّلت توقعات الاختبارات القديمة: 046 (89)، 048 (7)، 056 (37)، وأضيفت `supplier_statement` إلى 037 (25).
- **قاعدة الهامش:** الحد الافتراضي 200، 25% تحته و15% منه، تقريب لأقرب أوقية؛ «طريقة التقريب» (أقرب / 5 / 10 / بلا) والحد والنسبتان في إعدادات المشرف والصيدلية. أسعار المخزون لا تتغير.
- **المورد:** رقم الزبون، المندوب، هواتف إضافية، شروط الدفع؛ رصيد افتتاحي بتاريخ (يُسدد أولاً)؛ `/pro/suppliers/:id` كشف حساب مع Excel وطباعة (لا طباعة في تطبيق أندرويد).
- **الفاتورة:** خصم السطر (% أو مبلغ) و`cost_total` = بعد الخصم؛ «المرجع» اختياري؛ تاريخ الإدخال وأدخلها؛ صور في bucket خاص `purchase-invoices`.
- التفاصيل والحدود: `docs/REPORT-purchases.md` (قسم 061).

### 2026-12-26 — 061 ✅ لُصقت ونجحت (061=37، 015=212، 046=89، 048=7، 056=37، 037=25) ودُفعت (`a9ea963`)

### 2026-12-26 — شاشة الفاتورة كالورقية + «Remise» في الاستيراد ✅ مدفوعة (`251494a`، ويب فقط، بلا migration)
- الرأس في سطر واحد؛ المرجع وخصم الفاتورة والملاحظة في «خيارات أخرى». جدول: الدواء | الكمية | الدفعة | الانتهاء | سعر الشراء | Remise | المبلغ | سعر البيع (بطاقات تحت 1280px). Enter ينقل للخانة التالية. «صافي الدفع على الورقة» للمقارنة فقط ولا يُحفظ. `InvoiceLines.tsx` بدل `LineForm.tsx`.
- الاستيراد يقرأ «Remise» (% أو مبلغ)، ويسأل إن لم يتبيّن النوع.
- حالات الفشل المحلية: 009 ملف قديم؛ 031 و035 نقص في محاكاة Supabase المحلية (ينجحان بعد إكمالها)؛ 019 قائمة متقادمة في الاختبار (أضيف `rename_product`، 3/3).

### 2026-12-26 — 062–063 الموردون والزبائن بالدين، المعاملات المالية، مزامنة Suivi des Paies ✅ لُصقت ونجحت (062=30، 063=28، 015=227، 037=25، 050=41) ودُفعت (`fa3ed09`)
- `062_credit_customers.sql` (اختبار 30): الزبائن وتسديداتهم، وسيلة «دين»، إذن العامل، الكشف. `063_gti_dues_ledger.sql` (اختبار 28): ذمم GTI، سجل المعاملات وملخصه، آخر سعر شراء.
- 015 يصير 220 بعد 062 ثم 227 بعد 063؛ 037 يبقى 25؛ 050 عُدّل (الوسائل 6، يبقى 41).
- الواجهة: `/pro/customers`، `/pro/customers/:id`، `/pro/money`، `/pro/money/gti`؛ «دين» في شاشة الدفع؛ خانة المورد في «إضافة صنف»؛ تلميح «آخر سعر».
- التفاصيل والحدود: `docs/REPORT-parties.md`.

### 2026-12-26 — 064–066 تاريخ الفاتورة، دليل الموردين المشترك، الوحدات المجانية ورموز المورد ✅ لُصقت ونجحت (064=13، 065=17، 066=16، 063=28، 015=234، 037=25، الدليل 15) ودُفعت
- `064` (اختبار 13): الفاتورة المؤرخة في تاريخ الرصيد الافتتاحي أو قبله للتاريخ دائماً. `065` (17): دليل الموردين + `/admin/suppliers` + «استيراد أرقامي». `066` (16): مجاني، رمز المورد، PVP، دفعة على عدة فواتير مع وصل، مهلة المرتجع.
- محلياً: 015 = 227 بعد 064 ثم 234 بعد 065؛ 037 = 25؛ 063 (ملف محدَّث) = 28.
- ملفا الدليل (CSV وseed) فيهما حسابات بنكية: في `private_data/directory/` فقط، لا يدخلان git. التفاصيل: `docs/REPORT-directory.md`.

### 2026-12-26 — 067 إلغاء البيع وإرجاع الأصناف + إلغاء فاتورة شراء — ✅ لُصق واختباراته ناجحة بأعدادها المتوقعة (أكّده المستخدم) ودُفع إلى v2
- `067_returns_and_cancellations.sql` (اختبار 39). محلياً: 015 يصير 237، 029 = 27، 036 = 21، 037 = 25، 054 = 13، 055 = 12. عُدّل اختبار 029 (مفتاح `returns` الجديد).
- **البيع:** `return_sale` واحدة (إلغاء الكل أو أصناف)، لا حذف. تعود العلب لنفس الدفعات. المبلغ = المدفوع فعلاً؛ البيع بالدين يُنقص الدين أولاً. العامل: مبيعاته فقط، إن سمح المالك (مغلق افتراضياً)، خلال 24 ساعة (1–720).
- **الأرقام:** تُخصم في يوم الإرجاع (السجل، الصندوق، الإحصائيات، لوحة المجموعة، Excel وCSV)، و«المرتجعات» سطر منفصل. إقفالات اليوم السابقة للإرجاع يُعاد حساب المتوقع فيها.
- **الفاتورة:** `cancel_purchase` للمالك والشريك بسبب إلزامي؛ تُرفض إن خرج جزء من دفعاتها أو كان عليها مرتجع للمورد.
- التفاصيل وترتيب اللصق: `docs/REPORT-returns.md`.

### 2026-12-26 — 068–069 تحسين السرعة (بلا تغيير منطق) — ✅ لُصقت ونجحت كل الاختبارات (أكّده المستخدم 2026-12-27) ودُفعت
- `068_stock_read_speed.sql` (اختبار 10): سياسة قراءة `inventory` تُحسب مرة للاستعلام. `069_log_totals_speed.sql` (اختبار 6): شرط الربط في `sales_log_totals`. لا دالة عامة جديدة؛ 015 يبقى 237.
- الواجهة: صفحات متوازية (`data/pages.ts`)، الفرنسية والإنجليزية عند الطلب، شاشة المخزون، كتالوج في الذاكرة.
- التفاصيل: `docs/REPORT-speed.md`. ⏳ تجربة Realtime بعد 068 (بيع من جهاز، وشاشة المخزون على آخر).
- مفتوح: `getStockAlertCounts` محدود بـ1000 صف.

### 2026-12-27 — سرعة البحث وشاشة المخزون (واجهة فقط، بلا هجرة) — ✅ دُفعت مع تصدير Excel
- `lib/suggest.ts`: `suggestExact` ثم التقريبي (نفس النتائج)، الانتظار 80 مللي ثانية. `StockPanel`: آخر قائمة من الذاكرة، مقفلة حتى التحديث. التفاصيل: `docs/REPORT-speed.md` (الجولة الثانية).

### 2026-12-27 — تصدير Excel: أصناف المعاملات + المنتهية والنافدة — ✅ لُصقت 070 ونجحت كل الاختبارات (أكّده المستخدم) ودُفعت (`d8387ef`)
- ورقة «الأدوية» صارت الأولى في ملف المعاملات، مع الموظف وطريقة الدفع (واجهة فقط).
- `070_stock_alert_export.sql` (اختبار 12) + زر في `/pro/expiry` وفي المخزون عند «نفد». 015 يصير 238؛ 037 (ملف محدّث) 25.
- التفاصيل والحدود: `docs/REPORT-excel.md`.

### 2026-12-27 — 071 فاتورة البيع عند الطلب — ✅ لُصقت ونجحت كل الاختبارات بأعدادها (أكّده المستخدم) ودُفعت
- `071_sale_invoices.sql` (اختبار 24): ترويسة لكل صيدلية، `FAC-<سنة>-0001` بعدّاد مقفل، فاتورة واحدة لكل بيعة ومجمّدة. 015 يصير 242؛ 037 (ملف محدَّث) 25.
- اختبارات محلية على Postgres 17 (Docker): `supabase/tests/local/run_tests.sh` و`invoice_concurrency.sh` (120 جلسة، بلا تكرار).
- التفاصيل وترتيب اللصق والحدود: `docs/REPORT-invoices.md`.

### 2026-12-27 — زر «طباعة الفاتورة» في شاشة «تم البيع» — ⏳ دُفعت بطلب المستخدم، بانتظار تجربته على الموقع المباشر
- واجهة فقط فوق 071. التفاصيل: آخر `docs/REPORT-invoices.md`.
- إصلاح قص الفاتورة المطبوعة على A4: ⏳ دُفع بموافقة المستخدم، بانتظار تجربته على الموقع المباشر.
- الجولة الثانية (هوامش 18mm): ⏳ دُفعت بموافقة المستخدم، بانتظار تجربته. القص عند المستخدم لم يُعَد إنتاجه.

### 2026-12-27 — Code OTP par e-mail au lieu du lien — ⏳ commit local, **pas de push sans accord**
- Confirmation du compte (`/check-email`) et mot de passe oublié (`/reset-password`) : code à 6 chiffres (`verifyOtp` `signup` / `recovery`), renvoi après 60 s. Connexion par mot de passe inchangée. Les liens déjà envoyés restent valables.
- Ordre obligatoire : (1) push ; (2) l'utilisateur confirme que le champ du code est en ligne ; (3) Supabase : `Email OTP Length` = 6, puis `{{ .Token }}` dans les modèles « Confirm signup » et « Reset password ».
- Vérifié : build, 60 tests, Chromium 390 px avec faux backend. Pas de migration.

### 2026-12-27 — 072 الحضور بالزر والموقع (حذف التعرف على الوجه؛ المغادرة من أي مكان بقرار المستخدم) — ✅ لُصقت ونجحت 16/16 (أكّده المستخدم) ودُفعت؛ ⏳ تجربة /pro/clock على الهاتف
- الترتيب: `supabase/tests/072_precheck.sql` (قراءة فقط) ← لصق `072_clock_gps.sql` ← `072_clock_gps_test.sql` (16 سطراً) ← دفع.
- محلياً (Postgres 17): 072 = 16/16؛ 015 صار 244 (كان 242)؛ الباقي كما هو. إخفاقات موجودة من قبل: 015_clock_wrappers (20/21)، 017 (27/28)، 035 (stubs).
- دوال `check_in`/`check_out` القديمة وجداول الوجه باقية. **تنظيف لاحق (migration منفصلة)**: عدّل أولاً `remove_member` (033) و`delete_my_account` إن ذكرت الجدول، ثم احذف `check_in`/`check_out` (public + private)، `enroll_face`، `my_face_status`، `delete_my_face`، `delete_my_face_device`، `private.verify_presence/verify_face/to_embedding/face_match_threshold/max_face_references/max_face_devices`، `private.face_embeddings`، وامتداد `vector`.
- لم تُجرَّب شاشة `/pro/clock` في متصفح ولا APK.

### 2026-12-27 — 073 استيراد حسابات GTI (Liste de comptes): الموردون والزبائن وأرصدتهم — ✅ لُصقت ونجحت 9/9 (أكّده المستخدم) ودُفعت
- أداة للمستقبل: **لم تُستورد بيانات أي صيدلية**.
- `private.import_gti_accounts` (SQL Editor فقط). الاستعمال من `web/`: `node scripts/gti-accounts-sql.ts <pharmacy_id>` يقرأ `private_data/listecomptes.xlsx` ويكتب ملف معاينة ثم ملف استيراد في `private_data/` (خارج git).
- التصنيف: 401xxx مورد؛ 41xxxx و420xxx و4201 زبون؛ بقية حسابات الفئة 4 حسب اتجاه الرصيد؛ المستبعد: الحسابات المحاسبية و410001–410005 (طرق دفع). الأرصدة المعاكسة والصفرية لا تُدخل.
- التكرار بـ`name_key`: من له رصيد افتتاحي أو مؤرشف لا يُلمس.

### 2026-12-28 — 074 البيع بأي سعر موجب — ✅ لُصقت ونجحت 10/10 وprecheck سليم (أكّده المستخدم) ودُفعت
- المنع كان في `private.sell_cart` (050) وفي `useCart.ts`، ويخص العامل فقط. `074_free_sale_price.sql` يزيله: سعر العلبة حرّ لكل من يبيع.
- إعدادا المالك (إذن العامل وأقصى نسبة) صارا يخصان **خصم مجموع التذكرة** فقط.
- `private.sales.discount` = `greatest(كمية × (المسجّل − المدفوع), 0) + cart_discount`: البيع بأعلى ليس خصماً سالباً. المبالغ والربح والمخزون لم تتغير.
- الترتيب: `tests/074_precheck.sql` ← لصق 074 ← `074_free_sale_price_test.sql` (10) ← إعادة precheck ← دفع. عُدّلت 3 توقعات في اختبار 050 (يبقى 41).
- محلياً: 074 = 10/10، 050 = 41/41، 015 = 244؛ الإخفاقات القديمة كما هي (015_clock_wrappers، 017، 035). لم تُجرَّب شاشة البيع في متصفح.

### 2026-12-28 — صافي بطاقة البيع + 075 إشعار المتابع اليومي — ✅ لُصقت ونجح اختبارها (أكّده المستخدم) ودُفعت
- البطاقة تعرض المبلغ ناقص المرتجعات والأصلي مشطوباً (واجهة). `queue_viewer_daily` تقرأ `sales_daily_net`.
- الترتيب: `tests/075_precheck.sql` ← لصق 075 ← `075_viewer_daily_net_test.sql` (4) ← إعادة precheck ← دفع. التفاصيل: آخر `docs/REPORT-returns.md`.
- محلياً: 075 = 4/4، 044 = 61، 067 = 39، 015 = 244. البطاقة لم تُجرَّب في متصفح.

### 2026-12-28 — حذف «خصم على الإجمالي» من شاشة البيع — ✅ دُفع
- واجهة فقط. خيارا المالك المرتبطان به ما زالا في الإعدادات (قرار معلّق). التفاصيل: آخر `docs/REPORT-050-sales.md`.

### 2026-12-28 — 076 سعر الشراء في شاشة البيع لكل من يبيع — ✅ لُصقت ونجح اختبارها (أكّده المستخدم) ودُفعت؛ ⏳ تجربة شاشة البيع على الموقع
- `076_sale_costs.sql`: دالة قراءة `sale_costs` (مالك وعامل، لا المتابع). آخر سعر شراء للصنف، وإلا سعر أحدث دفعة مسعّرة. `stock_costs` والإحصاءات لم تتغير.
- الواجهة: السعر تحت كل صنف وبشكل بارز عند «تعديل السعر»، وتنبيه «بيع بخسارة» دون منع. يُحفظ في نسخة البيع دون اتصال.
- الترتيب: `tests/076_precheck.sql` ← لصق 076 ← `076_sale_costs_test.sql` (8) ← إعادة precheck ← دفع (الدفع يحمل أيضاً التزامات 075 وحذف الخصم: 075 أولاً).
- محلياً: 076 = 8/8، البناء سليم. لم تُجرَّب الشاشة في متصفح.

### 2026-12-28 — تبويب «الأرصدة» في المعاملات المالية — دُفع؛ ⏳ تجربة على الموقع
- واجهة فقط، بلا migration. `web/src/pro/parties/Balances.tsx` داخل `/pro/money?view=balances`، بالنماذج والدوال الموجودة.
- الإجمالي من `party_summary`: الرصيد السالب لا يُطرح (وصار إجمالي شاشة الموردين مثله). بطاقة الإحصاءات (`purchase_stats`) ما زالت تجمع السالب.
- البناء سليم، اختبارات الوحدة 62/62. لم تُجرَّب في متصفح.

### 2026-12-28 — شاشة «إدخال بضاعة» (دمج إضافة الدواء وفاتورة الشراء) — دُفع (وافق المستخدم على «شراء نقدي»، وغياب الإشعار، وتأجيل DCI)؛ ⏳ تجربة على الموقع
- واجهة فقط، بلا migration. `InvoiceEditor` هو الشاشة؛ مورّد «شراء نقدي» للنقد بلا مورّد؛ المداخل عبر `pro/purchases/stockIn.ts`. حُذف `SupplierFields` و`stockPurchase`.
- DCI للدواء الجديد في الشاشة مؤجّل (يحتاج migration).
- البناء سليم، 62/62. لم تُجرَّب في متصفح. التفاصيل: `docs/REPORT-stock-in.md`.

### 2026-12-29 — 077 تعديل سعر البيع لمعاملة منتهية — ⏳ بانتظار لصق 077 واختباره، ثم يدفع المستخدم
- دالة `change_sale_price` وسجل `private.sale_price_changes`، وزر «تعديل السعر» في المعاملات. التفاصيل والحالات الحدية: `docs/REPORT-sale-price.md`.
- الترتيب: لصق 077 ← `077_change_sale_price_test.sql` (23) ← `015_anonymous_guard_test.sql` ← دفع.
- محلياً: 077 = 23/23، 015 = 246، البناء سليم، 66/66. لم تُجرَّب في متصفح.

### 2026-12-29 — 078 إضافة عنصر إلى معاملة منتهية — ⏳ بانتظار لصق 078 واختباره، ثم يدفع المستخدم
- دالة `add_sale_item` وسجل `private.sale_item_additions` وزر «إضافة عنصر». التفاصيل: `docs/REPORT-add-sale-item.md`.
- الترتيب: (077 أولاً) ← لصق 078 ← `078_add_sale_item_test.sql` (22) ← `015_anonymous_guard_test.sql` ← دفع.
- محلياً: 078 = 22/22، 015 = 247، البناء سليم، 67/67. لم تُجرَّب في متصفح.
- ⚠️ 077: تعديل سعر بيع أجل أقدم من الرصيد الافتتاحي لا يغيّر الدين (لم يُصلَح).

### 2026-12-29 — 079 رفض تعديل سعر بيع أجل أقدم من الرصيد الافتتاحي — ⏳ commit محلي، بانتظار لصق 079 واختباره، **لا دفع قبل ذلك**
- إصلاح خلل 077 المذكور أعلاه (`debt_not_counted`). الترتيب: لصق 079 ← `079_price_change_debt_counted_test.sql` (8) ← دفع. التفاصيل: آخر `docs/REPORT-sale-price.md`.
- محلياً: 079 = 8/8، 077 = 23/23، 015 = 247، البناء سليم، 68/68. لم تُجرَّب في متصفح.

### 2026-12-29 — 080 فترات العمل، المرحلة 1 (إعدادات ونسبة الوقت) — ⏳ commit محلي، بانتظار لصق 080 واختباره
- الخطة والقرارات المعتمدة والمراحل السبع: `docs/REPORT-shifts.md`.
- الترتيب: لصق 080 ← `080_work_shifts_test.sql` (19) ← `015_anonymous_guard_test.sql` (249). محلياً كلها ناجحة. لا تبدأ المرحلة 2 قبل تأكيد المستخدم.

### 2026-12-29 — فترات العمل، المرحلة 2 (شاشة الإعدادات) — ⏳ commit محلي، الدفع بانتظار قرار المستخدم
- لُصقت 080 ونجحت اختباراتها (أكّده المستخدم). واجهة فقط. التفاصيل: `docs/REPORT-shifts.md`.
- لا أثر للإعداد قبل المراحل 3–7. لم تُجرَّب الشاشة في متصفح.

### 2026-12-29 — حقل تاريخ الصلاحية في إدخال البضاعة — ⏳ commit محلي، المستخدم يدفع بعد التقرير
- قناع `MM/AAAA` (`maskExpiry` / `typedExpiry` في `lib/expiry.ts`)، الخطأ يظهر عند اكتمال التاريخ أو مغادرة الحقل. واجهة فقط. محلياً: البناء سليم، 75/75. لم تُجرَّب في متصفح.

### 2026-12-29 — 081 فترات العمل، المرحلة 3 (المنتظر والإقفال والتقرير لكل فترة) — ⏳ commit محلي، بانتظار لصق 081
- الترتيب: لصق 081 ← `081_shift_till_test.sql` (17) ← 015 (252) و037 (ملف محدّث، 25) و053 (9). التفاصيل: `docs/REPORT-shifts.md`.
- **الدفع مؤجّل بقرار المستخدم** (يشمل المرحلة 2). لا تُقفل فترة من التطبيق قبل 082.

### 2026-12-29 — 082 فترات العمل، المرحلة 4 (حارس الصندوق المقفل حسب الفترة) — ⏳ commit محلي، بانتظار لصق 082
- الترتيب: لصق 082 ← `082_shift_guards_test.sql` (15) ← 052 (24) و067 (39) و077 (23) و078 (22). التفاصيل: `docs/REPORT-shifts.md`.
- ملاحظة: دُفعت المرحلة 2 مع دفع `859b2fb` رغم تأجيل الدفع.

### 2026-12-29 — فترات العمل، المرحلة 5 (شاشة الصندوق وتصدير Excel) — ⏳ commit محلي، لم يُدفع
- لُصقت 081 و082 ونجحت (أكّده المستخدم). التفاصيل: `docs/REPORT-shifts.md`.
- غير مدفوع: 081، 082، المرحلة 5. لا إقفال لفترة انتهى وقتها قبل انتهاء المهلة إلى أن تُبنى المرحلتان 6 و7.

### 2026-12-29 — 083 فترات العمل، المرحلة 6 (الحالة والتأكيد والمهلة) — ⏳ commit محلي، بانتظار لصق 083
- الترتيب: لصق 083 ← `083_shift_change_test.sql` (20) ← 081 (17) و015 (255). التفاصيل: `docs/REPORT-shifts.md`.
- الباقي: المرحلة 7 (التنبيه في الواجهة). الدفع مؤجّل بقرار المستخدم.

### 2026-12-29 — فترات العمل، المرحلة 7 (تنبيه الانتقال) — ⏳ commit محلي، بانتظار قرار الدفع
- لُصقت 083 ونجحت (أكّده المستخدم). الميزة كاملة: 080–083 + المراحل 2 و5 و7. التفاصيل وخطوات التجربة: `docs/REPORT-shifts.md`.
- جُرّبت في Chromium 390px مع خادم وهمي؛ لم تُجرَّب على الموقع.

### 2026-12-29 — 084 عمليات المالك بدون حساب (تسوية مورّد بدون صندوق، سحب مخزون بدون بيع) — ⏳ commit محلي، بانتظار لصق 084 واختباره، ثم يدفع المستخدم
- الترتيب: لصق 084 ← `084_owner_non_cash_test.sql` (24) ← 015 (258) و037 (ملف محدّث، 25). التفاصيل والحدود: `docs/REPORT-non-cash.md`.
- محلياً كلها ناجحة، البناء سليم، 81/81. لم تُجرَّب في متصفح.

### 2026-12-30 — تبسيط واجهة الصيدلي (فرع `ui-simplify`) — ✅ جرّب المستخدم المعاينة ووافق على الدمج في v2
- واجهة فقط، بلا migration. «المالية» بند واحد بتبويبات (سجل المعاملات، الصندوق، الديون)، وأسماء النظام القديم أزيلت من الواجهة، وحُذف إعدادا الخصم.
- **قرار المستخدم:** أزرار التصدير والروابط المتبادلة تبقى (حُذفت ثم أُعيدت).
- التفاصيل والصلاحيات وخطوات التجربة: `docs/REPORT-ui-simplify.md`.

### 2026-12-30 — دمج القائمة الثاني (فرع `nav-merge`) — ⏳ دُفع الفرع للمعاينة، **لا دمج في v2 قبل موافقة المستخدم**
- واجهة فقط، بلا migration. مراكز بتبويبات: «الفريق والحضور»، «المخزون» (مع المشتريات)، «البيع» (مع الطلبات)؛ العناوين لم تتغير. المتابع كذلك.
- البناء سليم، 81/81، وفُحص في Chromium بخادم وهمي. التفاصيل والصلاحيات وخطوات التجربة: `docs/REPORT-nav-merge.md`.
- **تعديلات لاحقة على الفرع نفسه:** سجل المعاملات قراءة فقط بزر «تنزيل Excel» واحد؛ التعديل وسحب الفاتورة في «معاملات اليوم» (`/pro/sell/today`)؛ «بيع» بدل «بيع بالمسح»؛ المخزون بلا تبويبات (المشتريات والموردون عبر المالية ← الديون ← إدارة الموردين). قيد «اليوم فقط» في الواجهة وحدها (فرضه على الخادم = migration لاحقة إن طُلب).
- **ثم (نفس الفرع):** «المعاملات الأخيرة» (3 أيام، `/pro/sell/recent`) بدل «معاملات اليوم»؛ السجل بفاتورة فقط؛ المخزون بلا «إضافة دواء» وبزر «سجل المشتريات»؛ لا «واجهة المواطن» في لوحة الصيدلية. **085_return_window** (مهلة العامل 3 أيام) ⏳ لم تُلصق؛ محلياً 9/9. بند لاحق: فرض المهلة و«اليوم فقط» على الخادم للمالك.
- **ثم:** «+» في المخزون يزيد 1 مباشرة؛ لا بطاقة «إدخال بضاعة» في الرئيسية. اختبار 085 لُصق بالخطأ على الإنتاج: يُلغي كل ما يُدخله (فُحص محلياً)، لا تنظيف. لصق migration 085 نفسها غير مؤكد.
- **ثم:** سجل المعاملات بلا أي زر على الصفوف؛ «سحب الفاتورة» في «المعاملات الأخيرة» وحدها.
- **ثم: الطلبات (الحجوزات):** الرئيسية إشعار وزر فقط؛ التسليم برمز الزبون (أو سبب يُسجَّل) مع طريقة الدفع. **086_reservation_handover** ⏳ لم تُلصق (محلياً 17/17)؛ زر «تم الاستلام» في المعاينة لا ينجح قبل لصقها. بند لاحق بعد دمج v2: إغلاق الدالتين القديمتين `mark_reservation_collected` و`_here` كي يُفرض الرمز على الخادم لكل العملاء.
- **ثم:** قناع إدخال رمز الحجز (الشرطة تلقائياً بعد DW وأحرف كبيرة). واجهة فقط، 85/85.

### 2026-12-30 — افتتاحية وإصلاحات (فرع `fixes-splash`) — ⏳ دُفع للمعاينة، **لا دمج في v2 قبل موافقة المستخدم**
- افتتاحية متحركة، عدّادات على الخادم (حدّ 1000)، DCI للدواء الجديد في الفاتورة، إيصال 80/58mm/A4 بشعار وعنوان.
- **087_purchase_dci_invoice_address** ⏳ لم تُلصق (محلياً 5/5). مسح بصمات الوجه: استعلام يشغّله المستخدم. التفاصيل: `docs/REPORT-fixes-splash.md`.

### 2026-12-30 — Limites imposées par le serveur (branche `server-hardening`) — ⏳ **porte de fusion : pas de fusion dans v2 sans accord**
- **088_server_limits** ⏳ à coller (puis `088_server_limits_test.sql`, 29 lignes). Exige 086. Ferme `mark_reservation_collected` et `_here` (revoke, réversible) ; prix, ajout de ligne et mode de paiement : vente du jour seulement, pour tous les rôles (`sale_not_today`) ; retour/annulation : 3 jours pour tous (le propriétaire confirme toujours une caisse fermée).
- Tests anciens adaptés à 088 (014, 015, 027, 029, 034, 052, 059, 067, 082, 085) : après 088 ils décrivent le nouveau comportement. 082 fait répondre `private.today_nkc()` un jour passé pendant quelques étapes (annulé avec le test) : ne pas le lancer en production sans besoin.
- Local (Docker) : tout passe sauf 4 échecs déjà présents avant (015_clock_wrappers, 017, 035, 037). 85/85, build et lint (avertissements existants) sans erreur. Non essayé sur l'aperçu.

### 2026-12-30 — لوحة الإشراف، المرحلة 1 (فرع `admin-panel`) — ⏳ **بوابة الدمج: لا دمج في v2 دون موافقة**
- بُنيت على الموجود: `private.admins` و`admin_log` و`admin_suspend`. الجديد: عرض للقراءة، نسخة احتياطية، حذف صيدلية/حساب، `/admin/audit`.
- **089_admin_panel** ⏳ لم تُلصق. الترتيب: 089 ← `089_admin_panel_test.sql` (34) ← 015. التفاصيل: `docs/REPORT-admin-panel.md`.
- محلياً: البناء سليم، 85/85، فحص Chromium بخادم وهمي. لم تُجرَّب على المعاينة.

## admin-panel — fixes after the merge of 089 (no migration)

- /admin: the side column scrolls by itself and « sign out » stays visible at its bottom; on a phone it closes every page.
- The action sheet of /admin/pharmacies submitted natively (page reload, request cut): fixed. Also read again: « unregistered » after a decision, the two-step banner after linking the app.
- Pushed to admin-panel only; not merged into v2.

### 2026-12-30 — حماية تسجيل الدخول (فرع `login-security`) — ⏳ دُفع الفرع، **لا دمج في v2 قبل موافقة المستخدم**
- دالة Edge `password-login` + `090_login_guard` (قفل 1/5/15 دقيقة لكل بريد+IP، يُسجَّل في سجل التدقيق). ⏳ لم تُلصق 090 ولم تُنشر الدالة.
- حدّ معروف: واجهة Auth المباشرة تتجاوز الدالة؛ علاجه اللاحق CAPTCHA. التفاصيل وخطوات التجربة: `docs/REPORT-login-security.md`.
