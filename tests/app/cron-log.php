<?php
// Run by supercronic in tests/php/compose.cron.yml, for tests/php/cron.sh.
// Writes what a scheduled Laravel command does: a long JSON log line on stderr
// (Monolog's JsonFormatter) and a line of plain output on stdout.
file_put_contents('php://stderr', json_encode([
    'message' => 'crontest-json',
    'level_name' => 'INFO',
    'padding' => str_repeat('a', 3000),
]) . "\n");

echo "crontest-stdout\n";
