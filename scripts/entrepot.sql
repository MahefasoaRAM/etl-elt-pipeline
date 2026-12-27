CREATE TABLE IF NOT EXISTS localisation (
  localisation_id SERIAL PRIMARY KEY,
  ville VARCHAR(255) NOT NULL,
  region VARCHAR(255) NOT NULL,
  CONSTRAINT uq_localisation UNIQUE (ville, region)
);

CREATE TABLE IF NOT EXISTS magasin (
  magasin_id SERIAL PRIMARY KEY,
  localisation_id INT NOT NULL REFERENCES localisation(localisation_id),
  reference VARCHAR(50) NOT NULL UNIQUE,
  nom VARCHAR(255) NOT NULL
);

CREATE TABLE IF NOT EXISTS fournisseur (
  fournisseur_id SERIAL PRIMARY KEY,
  reference VARCHAR(50) NOT NULL UNIQUE,
  nom VARCHAR(255) NOT NULL
);

CREATE TABLE IF NOT EXISTS categorie (
  categorie_id SERIAL PRIMARY KEY,
  nom VARCHAR(255) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS produit (
  produit_id SERIAL PRIMARY KEY,
  categorie_id INT NOT NULL REFERENCES categorie(categorie_id),
  fournisseur_id INT NOT NULL REFERENCES fournisseur(fournisseur_id),
  reference VARCHAR(50) NOT NULL UNIQUE,
  nom VARCHAR(255) NOT NULL
);

CREATE TABLE IF NOT EXISTS dim_date (
  date_id SERIAL PRIMARY KEY,
  date_complete DATE NOT NULL UNIQUE,
  jour INT NOT NULL CHECK (jour BETWEEN 1 AND 31),
  mois INT NOT NULL CHECK (mois BETWEEN 1 AND 12),
  nom_mois VARCHAR(20) NOT NULL,
  trimestre INT NOT NULL CHECK (trimestre BETWEEN 1 AND 4),
  annee INT NOT NULL,
  jour_semaine INT NOT NULL CHECK (jour_semaine BETWEEN 1 AND 7),
  nom_jour VARCHAR(20) NOT NULL,
  est_weekend BOOLEAN NOT NULL
);

CREATE TABLE IF NOT EXISTS fichier (
  fichier_id BIGSERIAL PRIMARY KEY,
  nom_fichier VARCHAR(500) NOT NULL,
  emplacement_source VARCHAR(1000),
  hash_sha256 CHAR(64) NOT NULL UNIQUE,
  statut VARCHAR(30) NOT NULL DEFAULT 'RECU',
  recu_le TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  commence_le TIMESTAMPTZ,
  termine_le TIMESTAMPTZ,
  lignes_recues INT NOT NULL DEFAULT 0 CHECK (lignes_recues >= 0),
  lignes_chargees INT NOT NULL DEFAULT 0 CHECK (lignes_chargees >= 0),
  lignes_rejetees INT NOT NULL DEFAULT 0 CHECK (lignes_rejetees >= 0),
  message_erreur TEXT,
  CONSTRAINT uq_fichier_nom UNIQUE (nom_fichier),
  CONSTRAINT ck_fichier_statut CHECK (
    statut IN ('RECU', 'EN_COURS', 'TRAITE', 'TRAITE_AVEC_REJETS', 'REJETE', 'ERREUR')
  )
);

CREATE TABLE IF NOT EXISTS preparation (
  preparation_id BIGSERIAL PRIMARY KEY,
  fichier_id BIGINT NOT NULL REFERENCES fichier(fichier_id),
  index_bon INT NOT NULL,
  index_ligne INT NOT NULL,
  numero_bon_brut TEXT,
  date_livraison_brute TEXT,
  reference_magasin_brute TEXT,
  reference_produit_brute TEXT,
  quantite_brute TEXT,
  donnees_brutes JSONB,
  statut VARCHAR(20) NOT NULL DEFAULT 'A_CONTROLER',
  motif_rejet TEXT,
  cree_le TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uq_preparation_ligne UNIQUE (fichier_id, index_bon, index_ligne),
  CONSTRAINT ck_preparation_statut CHECK (
    statut IN ('A_CONTROLER', 'VALIDE', 'REJETE', 'CHARGE')
  )
);

CREATE TABLE IF NOT EXISTS rejet (
  rejet_id BIGSERIAL PRIMARY KEY,
  fichier_id BIGINT NOT NULL REFERENCES fichier(fichier_id),
  preparation_id BIGINT REFERENCES preparation(preparation_id),
  index_bon INT,
  index_ligne INT,
  numero_bon TEXT,
  motif TEXT NOT NULL,
  donnees_brutes JSONB,
  rejete_le TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS livraison_entete (
  livraison_entete_id BIGSERIAL PRIMARY KEY,
  date_id INT NOT NULL REFERENCES dim_date(date_id),
  magasin_id INT NOT NULL REFERENCES magasin(magasin_id),
  numero_bon VARCHAR(100) NOT NULL UNIQUE,
  fichier_id BIGINT NOT NULL REFERENCES fichier(fichier_id),
  index_bon INT NOT NULL,
  CONSTRAINT uq_livraison_jour_magasin UNIQUE (date_id, magasin_id),
  CONSTRAINT uq_livraison_source_bon UNIQUE (fichier_id, index_bon)
);

CREATE TABLE IF NOT EXISTS livraison (
  livraison_id BIGSERIAL PRIMARY KEY,
  livraison_entete_id BIGINT NOT NULL REFERENCES livraison_entete(livraison_entete_id),
  produit_id INT NOT NULL REFERENCES produit(produit_id),
  fournisseur_id INT NOT NULL REFERENCES fournisseur(fournisseur_id),
  quantite INT NOT NULL CHECK (quantite > 0),
  index_ligne INT NOT NULL,
  fichier_id BIGINT NOT NULL REFERENCES fichier(fichier_id),
  CONSTRAINT uq_livraison_ligne UNIQUE (livraison_entete_id, index_ligne)
);

CREATE TABLE IF NOT EXISTS stg_produit (
  ref_produit     TEXT,
  libelle_produit TEXT,
  categorie       TEXT,
  ref_fournisseur TEXT
);

CREATE INDEX IF NOT EXISTS ix_preparation_fichier
  ON preparation(fichier_id);

CREATE INDEX IF NOT EXISTS ix_rejet_fichier
  ON rejet(fichier_id);

CREATE INDEX IF NOT EXISTS ix_livraison_date
  ON livraison_entete(date_id);

CREATE INDEX IF NOT EXISTS ix_livraison_magasin
  ON livraison_entete(magasin_id);

CREATE INDEX IF NOT EXISTS ix_livraison_produit
  ON livraison(produit_id);

CREATE INDEX IF NOT EXISTS ix_livraison_fournisseur
  ON livraison(fournisseur_id);

INSERT INTO dim_date (
  date_complete,
  jour,
  mois,
  nom_mois,
  trimestre,
  annee,
  jour_semaine,
  nom_jour,
  est_weekend
)
SELECT
  d::DATE,
  EXTRACT(DAY FROM d)::INT,
  EXTRACT(MONTH FROM d)::INT,
  TRIM(TO_CHAR(d, 'Month')),
  EXTRACT(QUARTER FROM d)::INT,
  EXTRACT(YEAR FROM d)::INT,
  EXTRACT(ISODOW FROM d)::INT,
  TRIM(TO_CHAR(d, 'Day')),
  EXTRACT(ISODOW FROM d)::INT IN (6, 7)
FROM generate_series(
  DATE '2026-01-01',
  DATE '2026-12-31',
  INTERVAL '1 day'
) AS serie(d)
ON CONFLICT (date_complete) DO NOTHING;
