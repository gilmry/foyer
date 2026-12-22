<?php

final class TemoinSql
{
    public function lire(\PDO $db, string $id, string $table): void
    {
        $db->query('SELECT * FROM todos WHERE id = ' . $id); // SAST-ROUGE
        $db->prepare("SELECT * FROM todos WHERE id = '$id'"); // SAST-ROUGE
        $db->exec(sprintf('DELETE FROM %s', $table)); // SAST-ROUGE
        $sql = 'SELECT * FROM ' . $table; // SAST-ROUGE
        $db->query($sql);
        $s = $db->prepare('SELECT * FROM todos WHERE id = ?');
        $s->execute([$id]);
    }
}
