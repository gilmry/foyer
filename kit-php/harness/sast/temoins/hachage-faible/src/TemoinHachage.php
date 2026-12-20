<?php

function empreintes(string $v): array
{
    return [
        md5($v), // SAST-ROUGE
        sha1($v), // SAST-ROUGE
        hash('md5', $v), // SAST-ROUGE
        hash('sha256', $v),
        hash_hmac('sha256', $v, 'cle'),
    ];
}
