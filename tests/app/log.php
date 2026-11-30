<?php
// Logs the way our apps do, for tests/php/logging.sh:
//  - a long JSON line on stderr, like Laravel's stderr channel with Monolog's
//    JsonFormatter (longer than php-fpm's default 1024-character limit)
//  - a PHP warning through error_log(), like Moodle and WordPress errors
$marker = preg_replace('/[^a-z0-9]/', '', $_GET['m'] ?? 'x');

file_put_contents('php://stderr', json_encode([
    'message'    => "logtest-json $marker",
    'level_name' => 'INFO',
    'channel'    => 'test',
    'padding'    => str_repeat('a', 5000),
]) . "\n");

error_log("logtest-error $marker");

header('Content-Type: text/plain');
echo "logged $marker\n";
