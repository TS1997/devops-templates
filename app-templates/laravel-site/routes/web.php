<?php

use Illuminate\Support\Facades\Route;
use Inertia\Inertia;

Route::localize(function () {
    Route::get('/', fn () => Inertia::render('welcome'))->name('home');

    require base_path('vendor/laravel/fortify/routes/routes.php');
    require __DIR__ . '/settings.php';
});
