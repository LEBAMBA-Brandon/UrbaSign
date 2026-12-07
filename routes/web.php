<?php

use Illuminate\Support\Facades\Route;
use Illuminate\Support\Facades\Storage;

Route::get('/', function () {
    return view('welcome');
});

// Sert les photos même si le lien `public/storage` n'existe pas sur le serveur
// (il est dans .gitignore, donc jamais créé sur Railway → erreur 404).
// Si le lien existe, le serveur web répond directement et cette route n'est pas appelée.
// Flysystem refuse les chemins avec ".." : pas d'accès hors du disque "public".
Route::get('/storage/{chemin}', function (string $chemin) {
    abort_unless(Storage::disk('public')->exists($chemin), 404);

    return Storage::disk('public')->response($chemin, null, [
        'Cache-Control' => 'public, max-age=604800',
    ]);
})->where('chemin', '.*');
