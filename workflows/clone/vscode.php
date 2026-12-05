<?php

use Alfred\Workflows\Workflow;

require __DIR__ . '/vendor/autoload.php';

$query = $argv[1];

$workflow = new Workflow;

$projects = [
    'clear estate client' => '/Users/keunbae/code/clearestate-app/client',
];

foreach ($projects as $name => $project) {
    if (strpos($name, $query)!== false) {
        $workflow->result()
            ->title($name)
            ->autocomplete($name)
            ->arg($project)
            ->valid(true);
    }
}

$dirs = [
    '/Users/keunbae/code/*',
    '/Users/keunbae/code/packages/*',
];

foreach ($dirs as $dir) {
    foreach (glob($dir, GLOB_ONLYDIR) as $project) {
        $name = basename($project);
        
        if (strpos($project, $query)!== false) {
            $workflow->result()
                ->title($name)
                ->autocomplete($name)
                ->arg($project)
                ->valid(true);
        }
    }
}

echo $workflow->output();
