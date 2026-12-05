<?php

require __DIR__ . '/vendor/autoload.php';

use Alfred\Workflows\Workflow;


$query = $argv[1];

$workflow = new Workflow;

$dirs = [
    '/Users/keunbae/code/*',
    '/Users/keunbae/code/packages/*',
];

foreach ($dirs as $dir) {
    foreach (glob($dir, GLOB_ONLYDIR) as $project) {
        $name = basename($project);
        
        if (stripos($project, $query)!== false) {
            $workflow->result()
                ->title($name)
                ->autocomplete($name)
                ->arg($project)
                ->valid(true);
        }
    }
}

echo $workflow->output();
