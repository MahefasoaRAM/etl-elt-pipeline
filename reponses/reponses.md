# RABARINJAKA ANDRIATSILAVO Mahefasoa M2 IA & Big Data

## Q1 - Plateforme

-> cf capture/docker_ps.png

## Q2 - Entrepôt

-> cf scripts/entrepot.sql & scripts/load_livraison.sql

La dimension temps est rempli automatiquement par la génération de serie de l'année 2026 du 1er janvier au 31 décembre par un interval d'un jour.

## Q3 - Simulation de l'ERP

-> cf scripts/depot_s3.py

Ce script charge les fichiers à traiter et il organise aussi le bucket pour ne pas que les fichiers s'éparpillent, les fichiers à traités sont dans incoming avec leurs catégorisations : référentiels, livraisons, et les fichiers traités dans archive avec les catégorisations : processed et rejected.

## Q4 - Référentiels

-> cf capture/nififlow.png & nififlow/etl-data.json

Si un référentiel est renvoyé avec un libellé modifié, cela va créer soulever un erreur car le flux ne vas pas reconnaitre ce nouveau libellé modifié et l'insertion des data de ce référentiel dans postgres ne sera pas effectué tant que le libellé ne soit corrigé ou modifié le flux.

## Q5 - Livraisons

-> cf capture/nififlow.png & nififlow/etl-data.json

Un fichier illisible sera directement placé dans rejected. les fichiers archivés les 58 fichiers autres que livraisons_2026-11-23.json qui est le seul rejeté car c'est un fichier illisible.

## Q6 - Contrôles et chargement

-> la liste des anomalies rencontrées sont : un fichier mal formaté, des quantité nulles ou négatives, date invalide, produit inconnu, magasin inconnu, quantité invalide (lettre au lieu de chiffre), date manquante, jour de livraison d'un magasin en double. Pour le fichier mal formater il faut le corriger pour avoir le vrai format; les quantité nulles ou négatives on peut les corriger si on a une souche pour avoir les bonnes quantités; les dates invalide on peut les corriger; pour produit inconnu et magasin inconnu le mieux c'est de rejeté; pour la quantité invalide on peut aussi les corriger, les dates manquantes on doit aussi les rejeté car on ne peut connaitre la vraie date de livraison; et pour les jour de livraison en double on peut les corriger. Ces règles sont placés dans Postgresql pour garantir la cohérence avec les référentiels et ainsi que les contraintes d'unicités. Le chargement relève de l'ELT.

## Q7 - Preuves

a) Nombre de lignes reçues = Nombre de lignes chargées + Nombre de lignes rejetées

SELECT nom_fichier, lignes_recues, lignes_chargees, lignes_rejetees, lignes_chargees + lignes_rejetees AS lignes_comptabilisees,
    CASE
        WHEN lignes_recues = lignes_chargees + lignes_rejetees
        THEN 'OK'
        ELSE 'ERREUR'
    END AS controle
FROM fichier
ORDER BY nom_fichier;

b) Idempotent

SELECT hash_sha256, COUNT(*) AS nombre
FROM fichier
GROUP BY hash_sha256
HAVING COUNT(*) > 1;

c) Une livraison par jour par magasin

SELECT d.date_complete, m.reference AS magasin, COUNT(*) AS nombre_livraisons
FROM livraison_entete le
JOIN dim_date d
    ON d.date_id = le.date_id
JOIN magasin m
    ON m.magasin_id = le.magasin_id
GROUP BY d.date_complete, m.reference;

Quantité livrée par ville et par catégorie

SELECT region, ville, categorie, SUM(quantite) AS quantite_livree
FROM v_livraisons
GROUP BY region, ville, categorie
ORDER BY region, ville, categorie;

## Q8 - Organisation

Pour chaque type d'anomalie, c'est le responsable de stock qui doit corriger la donnée dans l'entreprise, pour éviter l'erreur à la source il faut qu'il renseigne très bien les datas et de les faire à jour.

## Q9 - Qualité

Lignes reçues : 2571
Lignes chargées : 2535
Lignes rejetées : 36 ou , 1,4%
taux de rejet par motif :
    - date invalide 13 ou 36,11%
    - quantité nulle ou négative 6 ou 16,67%
    - jour de livraison magasin en double 5 ou 13,89%
    - date manquante 5 ou 13,89%
    - magasin inconnu 3 ou 8,33%
    - produit inconnu 3 ou 8,33%
    - quantité invalide 1 ou 2,77%

-> Après la mise en place du pipeline d'extraction des datas, des anomalies ont été rencontrées dont le taux est de 1,4% sur tout l'ensemble des données. Parmis ces anomiles les plus fréquentes sont et qui nécessitent d'être corriger et de bien à vérifier sont : des dates invalides : vous n'utilisez pas le même formatage pour les dates mais il y a différents formats renseigné; il y a aussi des quantité nulle ou négative; des jours de livraison magasin en double; des dates manquantes; des magasin et des produits inconnus; et aussi une quantité invalide à la place d'un chiffre vous avez mis une lettre. Les actions à faire sont : d'abord utiliser le même format pour chaque data renseigné, puis bien checker les quantités qui doivent être supérieures ou égale à 0, après vérie=fier que chaque champ est bien rempli pour qu'il n'y aura plus de données manquantes et enfin faire une relecture pour éviter les doublons.

## Question 10 - Ananlyses

a) quantité livrée par ville et par catégorie

SELECT region, ville, categorie, SUM(quantite) AS quantite_livree
FROM v_livraisons
GROUP BY region, ville, categorie
ORDER BY region, ville, categorie;

b) totaux par ville, par region et total général dans un seul résultat

SELECT COALESCE(region, 'TOTAL GENERAL') AS region,
       CASE
           WHEN GROUPING(region) = 1 THEN ''
           WHEN GROUPING(ville) = 1 THEN 'TOTAL REGION'
           ELSE ville
       END AS ville,
       SUM(quantite) AS quantite_livree
FROM v_livraisons
GROUP BY ROLLUP (region, ville)
ORDER BY v_livraisons.region, v_livraisons.ville;

c) totaux croisés région × catégorie avec tous les sous-totaux

SELECT COALESCE(region, 'TOUTES REGIONS') AS region,
       COALESCE(categorie, 'TOUTES CATEGORIES') AS categorie,
       SUM(quantite) AS quantite_livree
FROM v_livraisons
GROUP BY CUBE (region, categorie)
ORDER BY v_livraisons.region, v_livraisons.categorie;

d) quantités de novembre 2026 par catégorie

SELECT categorie, SUM(quantite) AS quantite_livree
FROM v_livraisons
WHERE annee = 2026 AND mois = 11
GROUP BY categorie
ORDER BY categorie;

e) octobre 2026, catégories Épicerie et Boissons, régions Analamanga et Haute Matsiatra

SELECT region, categorie, SUM(quantite) AS quantite_livree
FROM v_livraisons
WHERE annee = 2026 AND mois = 10
  AND categorie IN ('Épicerie', 'Boissons')
  AND region IN ('Analamanga', 'Haute Matsiatra')
GROUP BY region, categorie
ORDER BY region, categorie;

f) les deux magasins les plus livrés de chaque région

SELECT region, magasin, quantite_livree, rang
FROM (
    SELECT region, magasin, SUM(quantite) AS quantite_livree,
           RANK() OVER (PARTITION BY region ORDER BY SUM(quantite) DESC) AS rang
    FROM v_livraisons
    GROUP BY region, magasin_id, magasin
) classement
WHERE rang <= 2
ORDER BY region, rang, magasin;

g) évolution de chaque catégorie d'un mois à l'autre, en pourcentage

WITH mensuel AS (
    SELECT categorie, make_date(annee, mois, 1) AS mois_debut,
           SUM(quantite) AS quantite
    FROM v_livraisons
    GROUP BY categorie, annee, mois
),
calendrier AS (
    SELECT generate_series(MIN(mois_debut), MAX(mois_debut),
                           INTERVAL '1 month')::date AS mois_debut
    FROM mensuel
),
complet AS (
    SELECT k.categorie, cal.mois_debut, COALESCE(me.quantite, 0) AS quantite
    FROM (SELECT DISTINCT categorie FROM mensuel) k
    CROSS JOIN calendrier cal
    LEFT JOIN mensuel me USING (categorie, mois_debut)
)
SELECT categorie,
       to_char(mois_debut, 'YYYY-MM') AS mois,
       quantite,
       ROUND(100.0 * (quantite - LAG(quantite) OVER w)
             / NULLIF(LAG(quantite) OVER w, 0), 2) AS evolution_pct
FROM complet
WINDOW w AS (PARTITION BY categorie ORDER BY mois_debut)
ORDER BY categorie, mois_debut;

h) nombre de livraisons et quantité moyenne par livraison, par ville

SELECT region, ville,
       COUNT(DISTINCT livraison_entete_id) AS nb_livraisons,
       ROUND(SUM(quantite)::numeric
             / COUNT(DISTINCT livraison_entete_id), 2) AS quantite_moyenne
FROM v_livraisons
GROUP BY region, ville
ORDER BY region, ville;

i) catégories livrées par chaque fournisseur, avec les quantités

SELECT fournisseur, categorie, SUM(quantite) AS quantite_livree
FROM v_livraisons
GROUP BY fournisseur_id, fournisseur, categorie
ORDER BY fournisseur, categorie;

j) part de chaque catégorie dans le volume de chaque région

SELECT region, categorie,
       SUM(quantite) AS quantite_livree,
       ROUND(100.0 * SUM(quantite)
             / SUM(SUM(quantite)) OVER (PARTITION BY region), 2) AS part_pct
FROM v_livraisons
GROUP BY region, categorie
ORDER BY region, part_pct DESC;

## Question 11 - Interprétation

Non, on ne peut pas l'annoncer telle quelle au Directeur, car ces 2 mois n'ont pas le même nombre jours l'un est 31 et l'autre 30 donc il va y avoir un décalage; aussi le nombre de magasin à livrer pour ces 2 mois peut différer. Une variation de quantité vient d'une meilleure couverture des données vérifiée.

## Question 12 - Performance

La première optimisation c'est l'indexation sur les filtres et jointures pour que les livraisons du mois soient trouvées plus rapidement, aussi il récupère directement l'identifiant et il limite les lectures inutiles; son coût c'est un espace disque en plus, ralentissement léger sur insertion car l'index doit être mis à jour. La deuxième optimisation c'est la création de vue matérialisée agrégée cela aide à eviter de recalculer toutes les jointures à chaque consultation car elle lit une petite table déjà agréegée; son coût est aussi un espace disque en plus, temps de calcul lors du refresh et les nouvelles données ne sont jamais lues tant que la vue n'est pas actualisée. Le nombre de livraisons peut être pré-agrégé maismais pas par catégorie puis additionné, car un bon contenant plusieurs catégories est compté plusieurs fois.

## Question 13 - Fonctionnement continu

Après la première initialisation du projet, un watcher qui verifie et qui charge les documents vers S3, si un utilisateur place un ou plusieurs fichiers dans le livraisons_supplémentaires, ils seront chargés directement dans le bucket puis Nifi les détectera et va mettre à jour la base de données. A noter que les noms de fichiers placés dans livraisons et ou livraisons_supplémentaires doivent être différents car les fichiers déjà traités en avant ne seront plus retraités por éviter les doublons.

Les optimisations de la question 12 restent à jour automatiquement car l'indexation se fait sur les colonnes d'une table donc l'insertion de nouvelles données ne nécessite pas un lancement de commande pour le mettre à jour. Et concernant les vues matérialisées, c'est le flux dans NIFI qui se charge de le mettre à jour automatiquement après chaque insertion de nouvelles données.

## Question 14 - Restitution

Le tableau de bord est réalisé avec Metabase, lancé par Docker sur le port 3000.
La source de données est PostgreSQL, avec l'hôte Docker `postgres`, le port interne
`5432`, la base `${POSTGRES_DB}` et le rôle de lecture seule `metabase_ro`.

Le tableau de bord du directeur logistique contient quatre indicateurs :

1. quantité moyenne livrée par jour et par mois ;
2. quantité moyenne par livraison et par ville ;
3. répartition des catégories par région, exprimée en pourcentage ;
4. taux de lignes rejetées par mois de réception.

Les requêtes SQL correspondantes sont documentées dans `scripts/metabase.sql`.
Elles sont créées dans Metabase comme quatre questions SQL natives, puis ajoutées
au même tableau de bord avec des visualisations adaptées : courbe pour l'évolution
mensuelle, barres pour les villes, barres empilées à 100 % pour les catégories et
courbe pour le taux de rejet.

La vue matérialisée `mv_quantite_ville_categorie_mois` est rafraîchie par NiFi
après chaque chargement valide. Les visualisations Metabase lisent donc les données
actualisées sans recréer le tableau de bord.
