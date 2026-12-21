# Dawaï (دوائي) — Instructions pour Claude Code

## Contexte
Projet pour **Supabase Builder Day : Nouakchott** (hackathon, jeudi 10 décembre, 11h–15h).
Développeur : Sidi Mohamed, seul, sur Ubuntu (HP Laptop 14).
Le projet doit être accessible via un **lien public** (Vercel).

**Problème :** à Nouakchott, une pharmacie « de garde » affichée sur la liste est souvent fermée, et on fait plusieurs pharmacies pour trouver un médicament.
**Solution :** Dawaï montre au citoyen, en temps réel, les pharmacies **réellement ouvertes** (présence d'un employé prouvée par reconnaissance faciale + géolocalisation) et la **disponibilité** des médicaments (disponible / stock limité / indisponible, sans jamais révéler les quantités).

## Règles de travail (obligatoires)
- **Lis `docs/PLAN.md` au début de chaque session** (plan approuvé, état d'avancement, valeurs mesurées) et mets-le à jour après chaque étape validée.
- Réponds à l'utilisateur **en arabe** (le code, les commentaires et les commits restent en anglais).
- « اكتب كل تقاريرك ورسائلك للمستخدم بالعربية » : tous les rapports (`docs/REPORT-*.md` compris) et messages à l'utilisateur sont en arabe.
- Avance **par petites étapes claires**. Après chaque étape : dis exactement comment tester, puis **arrête-toi** et attends la confirmation.
- Ne fais **que** l'étape demandée. Ne commence pas l'étape suivante sans accord.
- **Pas de `sudo npm`, pas d'installation globale.** Utilise `npx` si besoin.
- **Vérifie les versions** installées (`node -v`, `npm view <pkg> version`, package.json) avant de supposer une API. Node actuel : v26 — si un paquet pose problème, signale-le avant de contourner.
- Commits git petits et clairs après chaque étape validée.
- **Ordre migration → code (v2 = branche de production sur Vercel)** : toute migration est d'abord **collée et testée dans Supabase** (fichier `supabase/tests/NNN_*_test.sql`, toutes les lignes « نجح ») **avant** le `push` du code qui en dépend. Tant que ce n'est pas fait : commit local seulement, pas de push.
- Tests SQL : remplir les tableaux avec `array_append(...)` et des types explicites (`'texte'::text`), jamais `tableau || 'littéral'` (lu comme un tableau → « malformed array literal ») ; le gestionnaire d'erreur affiche `SQLSTATE` + `SQLERRM` + la dernière étape.

## Sécurité (non négociable)
- **Claude ne se connecte jamais à la base de production, même en lecture seule** : ni MCP Supabase (`execute_sql`, `apply_migration`, `list_tables`…), ni `psql`, ni API, ni aucun autre moyen. Si une information de la base est nécessaire, Claude écrit la requête et **l'utilisateur la colle** dans le SQL Editor, puis renvoie le résultat. Même si un outil MCP Supabase apparaît comme disponible, ne pas l'utiliser.
- **Jamais** de clé `service_role` / `sb_secret_...` dans le code, le dépôt ou le front-end.
- Le front-end utilise uniquement `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` et, en option, `VITE_MAPTILER_KEY` (publique, limitée au domaine) dans `web/.env.local`.
- `.env*` (sauf `.env.example`) doit être dans `.gitignore` **avant le premier commit**.
- RLS activé sur **toutes** les tables. Les opérations sensibles passent par des fonctions RPC `security definer` avec vérification de `auth.uid()`.
- Les empreintes faciales (embeddings) ne sont **jamais** lisibles depuis le client : comparaison uniquement dans une fonction SQL (pgvector). Aucune photo de visage n'est stockée.

## Structure du dépôt (v2, branche `v2`)
- `web/` — application web Vite + React (toutes les commandes npm se lancent depuis `web/`)
- `mobile/` — application Flutter (à venir)
- `supabase/` — migrations, tests SQL, Edge Functions (partagés par web et mobile)
- `design/` — référence du nouveau design
- `docs/` — plan et documentation

## Architecture (web)
- **Tous les appels Supabase du web passent par une seule couche de données dans `web/src/data/`** : des fonctions claires et typées (ex. `getPharmacies`, `searchMedicine`, `sellMedicine`, `checkIn`, `subscribePharmacyStatus`).
- Les écrans et composants n'importent **jamais** le client Supabase directement : ils appellent uniquement `web/src/data/`.
- But : pouvoir changer de backend plus tard et partager les mêmes contrats (noms, paramètres, types de retour, codes d'erreur) avec l'app Flutter.
- Le code existant sera migré vers cette couche progressivement, étape par étape ; tout nouveau code respecte déjà la règle.

## Stack
- Vite + React + TypeScript + Tailwind CSS
- Supabase : Auth (email + vérification + mot de passe oublié), Postgres, RLS, Triggers, Realtime, pgvector, Edge Function
- Reconnaissance faciale : `@vladmandic/human` (dans le navigateur) — vérifier la taille de l'embedding avec la version installée
- Code-barres : `@zxing/browser` (le `BarcodeDetector` natif ne marche pas sur Chrome Linux)
- Carte : Leaflet (react-leaflet) ; source des tuiles à un seul endroit, `web/src/lib/map-style.ts` : MapTiler si `VITE_MAPTILER_KEY` (clé publique limitée au domaine), sinon OpenStreetMap
- Icônes : lucide-react
- i18n : arabe (par défaut, RTL), français, anglais (LTR) — tous les textes dans des fichiers de traduction
- Déploiement : GitHub (`sidimohamed05/pharmacie-de-garde`) + Vercel
- Le SQL est écrit dans `supabase/migrations/*.sql`, avec des `grant` explicites dans chaque migration (pas de CLI globale), et **collé par l'utilisateur** dans le SQL Editor de Supabase (voir « Sécurité »).

## Rôles
1. **Citoyen** — sans compte. Cherche un médicament, voit les pharmacies ouvertes maintenant, contacte par WhatsApp/appel.
2. **Pharmacien propriétaire** — crée la pharmacie (reçoit un code d'invitation), gère stock, employés, planning, gardes, voit les présences, réglages.
3. **Pharmacien employé** — rejoint avec le code (statut « en attente » jusqu'à validation) ou ajouté par le propriétaire via **email exact** ; pointe arrivée/départ ; vend (scan code-barres).

Premier écran (`/`) : l'accueil citoyen, directement. Le pharmacien passe par « أنا صيدلي » (bas de l'accueil, feuille des réglages) → `/login`, ou `/pro` s'il est déjà connecté.

## Modèle de données
- `profiles` (id → auth.users, full_name, email)
- `pharmacies` (name, quartier, address, phone, whatsapp (+222 + 8 chiffres), lat, lng, maps_url, owner_id, join_code unique, checkin_radius_m défaut 100, demo_mode bool)
- `pharmacy_members` (pharmacy_id, user_id, role owner|worker, status pending|active)
- `work_schedule` (pharmacy_id, user_id, date, start_time, end_time, is_garde)
- `attendance` (pharmacy_id, user_id, check_in_at, check_out_at, lat, lng, distance_m, method face|pin)
- `pharmacy_status` (pharmacy_id, is_open, on_duty_today, updated_at) — **public + Realtime**, mis à jour par triggers
- `medicines` (name, dci, form, barcode unique) — catalogue partagé, lecture publique
- `inventory` (pharmacy_id, medicine_id, quantity) — **privé** aux membres ; seul le propriétaire modifie ; la vente passe par RPC
- `availability` (pharmacy_id, medicine_id, in_stock, level) — **public + Realtime**, mis à jour par trigger depuis `inventory`
  - **Règle v2 (013)** : 3 niveaux, jamais de nombre : `available` (> 3) / `low` (1–3) / `out` (0), calculés **côté serveur** (`private.stock_level`, seul endroit du seuil) ; le client ne reçoit **jamais** la quantité. RPC publique `get_medicine_availability(medicine)` : pharmacies ouvertes maintenant qui ont le médicament + niveau + `open_until`.
- `face_embeddings` (user_id, embedding vector(N)) — aucune lecture client

RPC prévues : `create_pharmacy`, `join_pharmacy(code)`, `add_worker_by_email`, `approve_member`, `sell_medicine(pharmacy_id, barcode)`, `enroll_face(embeddings)`, `check_in(embedding, lat, lng)`, `check_out(embedding, lat, lng)`, `search_medicine(q)`.
Edge Function : `resolve-maps-link` (déplie un lien court Google Maps et extrait lat/lng). Le front affiche une mini-carte « Est-ce bien votre pharmacie ? » avant validation.

## Pointage (employé, depuis son téléphone)
1. Position GPS → distance calculée **côté serveur** ; refus si > `checkin_radius_m` (message clair : « Vous êtes à 340 m, rapprochez-vous »). `demo_mode` ignore la distance.
2. Visage + **preuve de vivacité** (clignement) → embedding → comparaison pgvector avec ses propres empreintes (1:1).
3. Arrivée / départ enregistrés. Si c'est une garde, `pharmacy_status.is_open` passe à vrai → tous les citoyens le voient en direct.
4. Après 3 échecs : validation par PIN du propriétaire.
Consentement explicite avant l'enregistrement du visage ; possibilité de supprimer ses données faciales.

## Design (v2)
Le nouveau design est **audacieux, moderne et marquant**. La référence est le dossier `design/` et les maquettes d'écrans que l'utilisateur enverra (« التصميم الجديد جريء وحديث ولافت، والمرجع هو ملفات design/ ونماذج الشاشات التي سأرسلها »).
Les anciennes règles visuelles (pas de dégradés, pas d'ombres, couleurs sobres) ne s'appliquent plus.

Règles d'interface conservées (accessibilité / bidi, indépendantes du style) :
- un statut = mot + icône (jamais la couleur seule)
- **Chaque nombre, téléphone ou distance passe par les composants de `web/src/components/Numbers.tsx`** (`<Num>`, `<Money>`, `<Distance>`, `<Phone>`, `<TimeRange>`, `<Ltr>`) : isolation bidi et `Intl.NumberFormat` selon la langue. Le téléphone s'affiche toujours en LTR (`+222 22 45 67 89`).
- textes naturels et concrets ; données réelles de Nouakchott pour la démo
- Logo de l'interface v2 : `design/logo-mark.svg` (copié dans `web/src/assets/`).
- Composants v2 dans `web/src/components/ui/` (vitrine : `/dev/ui`, en `npm run dev` seulement). Couleurs v2 = tokens `navy`, `teal`, `lime`, `mist`, `slate`, `edge`… dans `web/src/index.css` ; les tokens v1 n'existent plus.
- Les pages du pharmacien suivent le même système en attendant leurs maquettes.

## Priorités
1. **Base :** choix du rôle, comptes pharmaciens, création/adhésion pharmacie, stock, recherche citoyen + carte + page pharmacie (WhatsApp/appel/itinéraire).
2. **Effet waouh 1 :** pointage visage + GPS → « Ouverte maintenant » en temps réel.
3. **Effet waouh 2 :** scan code-barres → stock −1 → « Indisponible » en temps réel.
4. Puis : planning/gardes, tableau des présences, finitions, traductions FR/EN.
