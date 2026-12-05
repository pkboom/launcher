<?php

use Alfred\Workflows\Workflow;

require __DIR__ . '/vendor/autoload.php';

$query = $argv[1];

$workflow = new Workflow();

$dirs = [
  '/Users/keunbae/code/rendering-ios/setup',
  '/Users/keunbae/code/rendering-ios/desktop',
  '/Users/keunbae/code/rendering-ios/desktop/winServers',
  '/Users/keunbae/code/rendering-ios/ios',
  '/Users/keunbae/code/rendering-ios/android',
  '/Users/keunbae/code/rendering-ios/dev',
  '/Users/keunbae/code/rendering-ios/jetstream',
  '/Users/keunbae/code/inbox_monster_support'
];

foreach ($dirs as $dir) {
    foreach (glob("{$dir}/*.scpt") as $file) {
        $name = basename($file);
        $dir = basename(dirname($file));

        if (stripos($name, $query) !== false) {
            $workflow->result()
                ->title($name)
                ->subTitle($dir . '/' . $name)
                ->autocomplete($name)
                ->arg($file)
                ->valid(true);
        }
    }
}

echo $workflow->output();
