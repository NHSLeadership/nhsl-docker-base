<?php
// Effective PHP settings for tests/php/security.sh and image.sh (phpinfo() is disabled in the image)
header("Content-Type: text/plain");
foreach ([
    "cgi.fix_pathinfo",
    "opcache.enable",
    "opcache.validate_timestamps",
    "session.use_strict_mode",
    "session.cookie_httponly",
    "session.cookie_samesite",
    "upload_max_filesize",
    "post_max_size",
] as $name) {
    echo $name, "=", ini_get($name), "\n";
}
