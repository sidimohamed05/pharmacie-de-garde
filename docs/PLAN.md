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

Contrastes v2 mesurés : navy/lime 11,1:1 ; teal-dark sur teal-soft 4,7:1, sur blanc 5,2:1 ; slate sur blanc 5,1:1, sur mist 4,6:1 ; warn-ink/warn-soft 5,4:1 ; danger/danger-soft 5,8:1 ; on-navy 10,2:1 ; on-navy-muted 7,9:1. `teal` (#16B3A3) = 2,6:1 sur blanc → jamais pour du texte ; icône blanche sur teal (bouton central) 2,6:1, accepté car toujours accompagnée de son libellé.

## Avant le lancement public (obligatoire)
- **CAPTCHA (Cloudflare Turnstile)** sur la connexion anonyme (Supabase Auth → Attack Protection) : la limite de 2 réservations actives est par utilisateur anonyme, et on peut en créer de nouveaux (Supabase limite seulement par IP).
- Fournisseur de tuiles de carte pour la production (politique d'usage OSM).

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
