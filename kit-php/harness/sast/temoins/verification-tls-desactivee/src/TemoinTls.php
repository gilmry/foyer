<?php

function appeler(\CurlHandle $c): void
{
    curl_setopt($c, CURLOPT_SSL_VERIFYPEER, false); // SAST-ROUGE
    curl_setopt($c, CURLOPT_SSL_VERIFYHOST, 0); // SAST-ROUGE
    curl_setopt($c, CURLOPT_SSL_VERIFYPEER, true);
    $ctx = stream_context_create(['ssl' => ['verify_peer' => false]]); // SAST-ROUGE
}
