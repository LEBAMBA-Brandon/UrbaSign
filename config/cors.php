<?php

/*
| CORS : autorise les applis web (tala et mono sur Vercel) à appeler l'API.
| Copie de la config par défaut de Laravel + "storage/*" : sur le web, Flutter
| télécharge les photos avec une requête JavaScript, qui exige ces en-têtes.
*/

return [

    'paths' => ['api/*', 'sanctum/csrf-cookie', 'storage/*'],

    'allowed_methods' => ['*'],

    'allowed_origins' => ['*'],

    'allowed_origins_patterns' => [],

    'allowed_headers' => ['*'],

    'exposed_headers' => [],

    'max_age' => 0,

    // Authentification par jeton Bearer (Sanctum) : pas de cookies à partager.
    'supports_credentials' => false,

];
