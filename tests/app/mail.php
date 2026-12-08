<?php
// Sends a message with mail() for tests/php/image.sh. ?m= goes in the subject;
// ?f=1 also passes -f, as WordPress and PHPMailer can.
header("Content-Type: text/plain");
$m = preg_replace('/[^a-z0-9]/i', '', $_GET['m'] ?? '');
$params = isset($_GET['f']) ? '-fbounce@app.example' : '';
var_dump(mail('someone@example.com', "mailtest $m", "body", "From: Test App <noreply@app.example>", $params));
