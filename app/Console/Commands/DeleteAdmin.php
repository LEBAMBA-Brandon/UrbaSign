<?php

namespace App\Console\Commands;

use App\Models\User;
use Illuminate\Console\Attributes\Description;
use Illuminate\Console\Attributes\Signature;
use Illuminate\Console\Command;

#[Signature('app:delete-admin {email? : L\'adresse e-mail de l\'utilisateur à supprimer}')]
#[Description('Delete a user account by email')]
class DeleteAdmin extends Command
{
    public function handle(): int
    {
        $email = $this->argument('email') ?? $this->ask('Adresse e-mail de l\'utilisateur à supprimer');
        $email = mb_strtolower(trim((string) $email));

        if ($email === '') {
            $this->error('Veuillez fournir une adresse e-mail valide.');

            return self::FAILURE;
        }

        $user = User::where('email', $email)->first();

        if (! $user) {
            $this->error("Aucun utilisateur trouvé avec l'adresse : {$email}");

            return self::FAILURE;
        }

        $this->warn("Utilisateur trouvé : {$user->prenom} {$user->nom} (Rôle : {$user->role})");

        if (! $this->confirm("Voulez-vous vraiment supprimer définitivement ce compte ?")) {
            $this->info('Suppression annulée.');

            return self::SUCCESS;
        }

        $user->delete();

        $this->info("L'utilisateur {$email} a été supprimé avec succès.");

        return self::SUCCESS;
    }
}
