# Pipeline ETL SeaweedFS, Apache NiFi et PostgreSQL

Ce projet met en place un pipeline ETL/ELT local composé de :

- PostgreSQL pour l’entrepôt de données ;
- SeaweedFS comme stockage objet compatible S3 ;
- Apache NiFi pour l’orchestration et le chargement ;
- Metabase pour la restitution et le tableau de bord ;
- un watcher Python qui dépose automatiquement les nouveaux fichiers dans SeaweedFS.

Le projet est prévu pour être lancé avec Docker Compose. La commande principale est :

```bash
./scripts/initialiser_projet.sh
```

Cette commande crée la base, les tables, les fonctions SQL, les vues, le bucket S3,
le rôle de lecture Metabase et démarre les services. Le flux NiFi doit cependant être
importé et activé une première fois depuis l’interface NiFi.

## 1. Prérequis

Installer sur le poste local :

- Git ;
- Docker Engine ;
- Docker Compose v2, utilisé avec `docker compose` ;
- `curl` pour les contrôles de disponibilité de SeaweedFS ;
- au moins 4 Go de mémoire disponibles pour Docker.

Metabase reçoit une limite de `1 Go` et un tas Java maximal de `768 Mo`. Cette
configuration est nécessaire pour éviter l’erreur `OutOfMemoryError: Java heap space`
pendant son démarrage.

Vérifier l’installation :

```bash
docker --version
docker compose version
curl --version
```

Les ports suivants doivent être libres :

| Service | Port local | Utilisation |
|---|---:|---|
| PostgreSQL | `5433` | connexion depuis le poste local |
| SeaweedFS S3 | `8333` | endpoint S3 local |
| SeaweedFS Master | `9333` | administration SeaweedFS |
| SeaweedFS Volume | `8080` | service de volume |
| SeaweedFS Filer | `8888` | service Filer |
| NiFi | `8443` | interface web NiFi en HTTPS |
| Metabase | `3000` | interface web Metabase |

## 2. Cloner le projet

```bash
git clone <https://github.com/MahefasoaRAM/etl-elt-pipeline.git>
cd etl-elt-pipeline
```

Le nom du dossier dépend du nom choisi pour le dépôt Git.

## 3. Préparer le fichier `.env`

Créer le fichier local à partir du modèle :

```bash
cp .env.example .env
```

Modifier ensuite `.env` et remplacer toutes les valeurs d’exemple :

```env
POSTGRES_USER=admin
POSTGRES_PASSWORD=un_mot_de_passe_postgres
POSTGRES_DB=tp23

S3_ACCESS_KEY=tp23
S3_SECRET_KEY=un_secret_s3

NIFI_USERNAME=admin
NIFI_PASSWORD=un_mot_de_passe_nifi_dau_moins_12_caracteres

METABASE_DB_USER=metabase
METABASE_DB_PASSWORD=un_mot_de_passe_metabase
MB_ENCRYPTION_SECRET_KEY=une_cle_longue_et_stable
```

Règles importantes :

- `POSTGRES_USER` doit correspondre à l’utilisateur renseigné dans le service NiFi `DBCPConnectionPool` ;
- `METABASE_DB_PASSWORD` est le mot de passe du rôle de lecture Metabase, pas celui de l’administrateur PostgreSQL ;
- `MB_ENCRYPTION_SECRET_KEY` doit rester identique après les redémarrages de Metabase ;
- ne pas utiliser `localhost` comme adresse entre les conteneurs.

Avant de continuer, vérifier que les variables Metabase sont bien présentes :

```bash
grep -E '^(POSTGRES_|S3_|NIFI_|METABASE_|MB_)' .env
```

## 4. Vérifier la configuration Docker

Cette commande vérifie le fichier Compose sans démarrer les services :

```bash
docker compose config --quiet
```

Si elle signale une variable absente, revenir à l’étape 3 et compléter `.env`.

## 5. Initialiser et démarrer le projet

Rendre le script exécutable puis le lancer :

```bash
chmod +x scripts/initialiser_projet.sh
./scripts/initialiser_projet.sh
```

Le script réalise les opérations suivantes dans l’ordre :

1. démarre PostgreSQL et SeaweedFS ;
2. attend que PostgreSQL et SeaweedFS soient disponibles ;
3. crée la base `tp23` si elle n’existe pas ;
4. crée les tables avec `scripts/entrepot.sql` si l’entrepôt est absent ;
5. installe les fonctions de chargement avec `scripts/load_livraison.sql` ;
6. crée ou met à jour les vues avec `scripts/vues.sql` ;
7. crée le rôle PostgreSQL en lecture seule pour Metabase ;
8. crée le bucket `etl-data` et dépose les fichiers de départ ;
9. démarre le watcher S3, NiFi et Metabase.

Pour contrôler l’état des conteneurs :

```bash
docker compose ps
```

Consulter les logs en cas de problème :

```bash
docker compose logs --tail=100 postgres
docker compose logs --tail=100 seaweedfs
docker compose logs --tail=100 nifi
docker compose logs --tail=100 metabase
docker compose logs --tail=100 depot-s3-watcher
```

## 6. Accéder aux services

### NiFi

Ouvrir :

```text
https://localhost:8443/nifi
```

Utiliser `NIFI_USERNAME` et `NIFI_PASSWORD` du fichier `.env`. Le certificat local
peut être auto-signé ; le navigateur peut afficher un avertissement lors du premier accès.

### Metabase

Ouvrir :

```text
http://localhost:3000
```

Lors de la première ouverture, créer le compte administrateur Metabase.

### PostgreSQL depuis le poste local

Utiliser :

```text
hôte     : localhost
port     : 5433
base     : POSTGRES8DB
utilisateur : POSTGRES_USER
mot de passe : POSTGRES_PASSWORD
```

Depuis un conteneur, utiliser `postgres:5432`, jamais `localhost:5433`.

## 7. Importer et configurer le flux NiFi

Le fichier du flux est :

```text
nififlow/etl-data.json
```

### 7.1 Import du flux

Dans NiFi :

1. se connecter avec le compte défini dans `.env` ;
2. créer un Process Group, faire un clique droite et choisir importer fichier ;
3. importer le fichier `nififlow/etl-data.json` comme définition de flux ;
4. ouvrir le Process Group importé ;
5. vérifier les services contrôleurs dans le menu `Controller Services`.

Le volume `nifi_config` conserve la configuration NiFi. Après un simple redémarrage,
le flux reste présent. Après `docker compose down -v`, ce volume est supprimé et le flux
doit être importé de nouveau.

### 7.2 Service `DBCPConnectionPool`

Ce service est utilisé par `PutDatabaseRecord`, `QueryRecord`, `LookupRecord` et `PutSQL`.
Renseigner les propriétés suivantes :

| Propriété NiFi | Valeur |
|---|---|
| Database Driver Locations | `/opt/nifi/nifi-current/jdbc/postgresql-42.7.15.jar` |
| Database Driver Class Name | `org.postgresql.Driver` |
| Database Connection URL | `jdbc:postgresql://postgres:5432/tp23` |
| Database User | valeur de `POSTGRES_USER` dans `.env` |
| Password Source | `Password` |
| Database Password | valeur de `POSTGRES_PASSWORD` dans `.env` |
| Maximum Pool Size | `8` |

Le point essentiel est l’URL : NiFi est dans le réseau Docker, donc le serveur PostgreSQL
s’appelle `postgres`. L’adresse `localhost` pointerait vers le conteneur NiFi lui-même et
provoquerait une erreur de connexion.

Après la configuration, cliquer sur `Enable` pour `DBCPConnectionPool`.

### 7.3 Service `SeaweedFS-Credentials`

Renseigner :

| Propriété NiFi | Valeur |
|---|---|
| Access Key ID | valeur de `S3_ACCESS_KEY` |
| Secret Access Key | valeur de `S3_SECRET_KEY` |
| Use Default Credentials | `false` |
| Use Anonymous Credentials | `false` |

Les processeurs S3 utilisent déjà :

```text
Bucket              : etl-data
Endpoint Override   : http://seaweedfs:8333
Use Path Style      : true
Region              : us-west-2
```

Ici encore, il faut utiliser le nom Docker `seaweedfs` et non `localhost`.

### 7.4 Autres services contrôleurs

Activer également les services nécessaires :

- `CSVReader` pour les fichiers CSV de référentiels ;
- `JsonTreeReader` pour les fichiers JSON de livraisons ;
- `JsonRecordSetWriter` pour les enregistrements NiFi ;
- `lookupLocalisation` ;
- `lookupCategorie` ;
- `lookupFournisseur`.

Les services de lookup doivent utiliser `DBCPConnectionPool` comme service de connexion.

Après activation, vérifier qu’aucun service ne reste en état `Invalid` ou `Disabled`.

### 7.5 Démarrer le flux

Démarrer le Process Group après avoir activé les services contrôleurs.

Le flux contient notamment :

- les branches de chargement des référentiels ;
- les branches de validation des livraisons ;
- la branche des fichiers rejetés ;
- le rafraîchissement de `mv_quantite_ville_categorie_mois` après chaque chargement valide ;
- l’archivage S3 uniquement après le chargement et le rafraîchissement réussis.

## 8. Fonctionnement automatique des nouveaux fichiers

Le watcher `depot-s3-watcher` vérifie les dossiers locaux toutes les 10 secondes :

```text
referentiels/                    -> incoming/referentiels/
livraisons/                      -> incoming/livraisons/
livraisons_supplementaires/      -> incoming/livraisons/
```

Un utilisateur peut donc déposer un nouveau fichier dans `livraisons_supplementaires/`
sans lancer une nouvelle commande Docker.

NiFi détecte ensuite le fichier avec `ListS3`, le récupère, le valide, le charge dans
PostgreSQL et rafraîchit la vue matérialisée. Les fichiers déjà connus par leur hash
ne sont pas rechargés comme nouvelles données.

Les noms de fichiers doivent rester uniques. Un fichier placé dans le mauvais dossier
peut être repris par le watcher, mais il sera tout de même classé sous
`incoming/livraisons/` dans S3.

## 9. Configurer Metabase

Dans Metabase, ajouter une base de données PostgreSQL avec les paramètres suivants :

| Champ Metabase | Valeur |
|---|---|
| Host | `postgres` |
| Port | `5432` |
| Database name | `POSTGRES_DB` |
| User | valeur de `METABASE_DB_USER` |
| Password | valeur de `METABASE_DB_PASSWORD` |

Le rôle est créé automatiquement par `scripts/metabase_init.sql` avec des droits de
lecture seule.

Le fichier `scripts/metabase.sql` contient quatre requêtes à créer comme questions SQL
natives séparées dans Metabase :

1. quantité moyenne livrée par jour et par mois ;
2. quantité moyenne par livraison et par ville ;
3. répartition des catégories par région ;
4. taux de lignes rejetées par mois.

Ajouter ces quatre questions à un tableau de bord nommé par exemple
`Suivi logistique`.

La création du rôle PostgreSQL est automatisée, mais les questions et le tableau de bord
Metabase sont créés dans l’interface Metabase. Ils sont stockés dans le volume
`metabase_data` et restent disponibles après un redémarrage normal.

## 10. Vérifications fonctionnelles

Vérifier le nombre de fichiers enregistrés dans PostgreSQL :

```bash
docker compose exec -T postgres \
  psql -U admin -d tp23 \
  -c "SELECT statut, COUNT(*) FROM fichier GROUP BY statut ORDER BY statut;"
```

Vérifier les données de livraison :

```bash
docker compose exec -T postgres \
  psql -U admin -d tp23 \
  -c "SELECT COUNT(*) AS lignes_livraison FROM livraison;"
```

Vérifier la vue matérialisée :

```bash
docker compose exec -T postgres \
  psql -U admin -d tp23 \
  -c "SELECT COUNT(*) FROM mv_quantite_ville_categorie_mois;"
```

Si `POSTGRES_USER` n’est pas `admin`, remplacer `admin` dans ces commandes par la valeur
réelle de `.env`.

## 11. Erreurs fréquentes

### `No suitable driver` ou erreur JDBC

Le fichier JDBC manque ou son chemin est incorrect. Vérifier :

```bash
ls -lh jdbc/postgresql-42.7.15.jar
```

Puis vérifier la propriété `Database Driver Locations` dans `DBCPConnectionPool`.

### `Connection refused` vers PostgreSQL

Dans NiFi, remplacer `localhost` par `postgres` et utiliser le port interne `5432`.

### `Unable to load credentials` avec S3

Vérifier le service `SeaweedFS-Credentials`, les variables S3 dans `.env`, l’endpoint
`http://seaweedfs:8333` et l’activation du service contrôleur.

### Le flux NiFi ne traite aucun fichier

Vérifier successivement :

1. `docker compose ps` ;
2. les logs de `depot-s3-watcher` ;
3. la présence des objets dans le bucket `etl-data` ;
4. le préfixe `incoming/livraisons/` ou `incoming/referentiels/` dans `ListS3` ;
5. le démarrage du Process Group NiFi ;
6. l’absence de données bloquées dans les files d’attente.

### Metabase ne peut pas se connecter à PostgreSQL

Dans la configuration de la source Metabase, utiliser `postgres:5432`, et non
`localhost:5433`. Vérifier aussi que le rôle `METABASE_DB_USER` existe dans PostgreSQL.

## 12. Arrêt et remise à zéro

Arrêter les services sans supprimer les données :

```bash
docker compose down
```

Supprimer tous les volumes Docker du projet, y compris PostgreSQL, SeaweedFS, NiFi et
Metabase :

```bash
docker compose down -v
```

Cette deuxième commande est destructive pour les données stockées dans les volumes.
Après son exécution, relancer :

```bash
./scripts/initialiser_projet.sh
```

Puis réimporter `nififlow/etl-data.json` dans NiFi et reconfigurer les services contrôleurs.

Les dossiers locaux `referentiels/`, `livraisons/` et `livraisons_supplementaires/` ne sont
pas supprimés par `docker compose down -v`.

## 13. Structure importante du dépôt

```text
.
├── docker-compose.yml
├── .env.example
├── Dockerfile.depot-s3
├── configs3.json
├── jdbc/
│   └── postgresql-42.7.15.jar
├── nififlow/
│   └── etl-data.json
├── scripts/
│   ├── depot_s3.py
│   ├── initialiser_projet.sh
│   ├── entrepot.sql
│   ├── load_livraison.sql
│   ├── vues.sql
│   ├── metabase_init.sql
│   └── metabase.sql
├── referentiels/
├── livraisons/
└── livraisons_supplementaires/
```
