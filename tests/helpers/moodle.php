<?php

define('CLI_SCRIPT', true);
require_once('/usr/share/nginx/html/moodle/config.php');
require_once($CFG->libdir . '/clilib.php');

$command = $argv[1] ?? '';

switch ($command) {
    case 'environment':
        echo json_encode([
            'php' => PHP_VERSION,
            'sodium' => extension_loaded('sodium'),
            'xsendfile' => $CFG->xsendfile ?? null,
            'aliases' => $CFG->xsendfilealiases ?? [],
            'release' => $CFG->release ?? '',
        ]);
        break;

    case 'upload-repository':
        echo $DB->get_field('repository', 'id', ['type' => 'upload', 'visible' => 1], IGNORE_MULTIPLE) ?: '';
        break;

    case 'user-context':
        $user = core_user::get_user_by_username('admin', '*', MUST_EXIST);
        echo context_user::instance($user->id)->id;
        break;

    case 'draft-itemid':
        $USER = core_user::get_user_by_username('admin', '*', MUST_EXIST);
        echo file_get_unused_draft_itemid();
        break;

    case 'scheduled-runtime':
        $since = (int)($argv[2] ?? 0);
        echo $DB->count_records_select('task_scheduled', 'lastruntime >= :since', ['since' => $since]);
        break;

    default:
        fwrite(STDERR, "Unknown command\n");
        exit(2);
}
