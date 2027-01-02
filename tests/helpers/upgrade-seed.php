<?php

define('CLI_SCRIPT', true);
require_once('/usr/share/nginx/html/moodle/config.php');
require_once($CFG->libdir . '/clilib.php');
require_once($CFG->dirroot . '/course/lib.php');
require_once($CFG->dirroot . '/user/lib.php');
require_once($CFG->libdir . '/enrollib.php');

$command = $argv[1] ?? '';
$studentuser = 'student';
$studentpass = 'MoodleUlt13-StudentPass';
$courseshortname = 'ult13upgrade';
$filename = 'ult13-upgrade.bin';

switch ($command) {
    case 'seed':
        $filepath = $argv[2] ?? '';
        if (!is_readable($filepath)) {
            fwrite(STDERR, "File to seed is not readable: $filepath\n");
            exit(2);
        }

        $admin = core_user::get_user_by_username('admin', '*', null, MUST_EXIST);

        $student = core_user::get_user_by_username($studentuser);
        if ($student) {
            $studentid = $student->id;
        } else {
            $user = (object)[
                'auth' => 'manual',
                'confirmed' => 1,
                'mnethostid' => $CFG->mnet_localhost_id,
                'username' => $studentuser,
                'password' => $studentpass,
                'email' => 'student@example.com',
                'firstname' => 'ULT-13',
                'lastname' => 'Student',
                'city' => 'Test',
                'country' => 'DE',
                'lang' => 'en',
            ];
            $studentid = user_create_user($user, true, false);
            $student = $DB->get_record('user', ['id' => $studentid], '*', MUST_EXIST);
            update_internal_user_password($student, $studentpass);
        }

        $course = $DB->get_record('course', ['shortname' => $courseshortname]);
        if (!$course) {
            $course = create_course((object)[
                'fullname' => 'ULT-13 Upgrade Course',
                'shortname' => $courseshortname,
                'summary' => 'Course created by the ULT-13 upgrade test.',
                'summaryformat' => FORMAT_HTML,
                'category' => core_course_category::get_default()->id,
                'format' => 'topics',
                'numsections' => 1,
                'visible' => 1,
            ]);
        }

        $manual = enrol_get_plugin('manual');
        $instance = $DB->get_record('enrol', ['courseid' => $course->id, 'enrol' => 'manual']);
        if (!$instance) {
            $instanceid = $manual->add_instance($course);
            $instance = $DB->get_record('enrol', ['id' => $instanceid], '*', MUST_EXIST);
        }
        $studentroleid = $DB->get_field('role', 'id', ['shortname' => 'student'], MUST_EXIST);
        if (!$DB->record_exists('user_enrolments', ['enrolid' => $instance->id, 'userid' => $studentid])) {
            $manual->enrol_user($instance, $studentid, $studentroleid);
        }

        $coursecontext = context_course::instance($course->id);
        $fs = get_file_storage();
        $fs->create_file_from_pathname([
            'contextid' => $coursecontext->id,
            'component' => 'course',
            'filearea' => 'summary',
            'itemid' => 0,
            'filepath' => '/',
            'filename' => $filename,
            'userid' => $admin->id,
        ], $filepath);

        echo json_encode([
            'release' => $CFG->release,
            'version' => $CFG->version,
            'courseid' => (int)$course->id,
            'courseshortname' => $course->shortname,
            'studentid' => (int)$studentid,
            'studentusername' => $studentuser,
            'coursecontextid' => (int)$coursecontext->id,
            'fileurl' => $CFG->wwwroot . '/pluginfile.php/' . $coursecontext->id . '/course/summary/0/' . $filename,
        ]);
        break;

    case 'check':
        $admin = core_user::get_user_by_username('admin', '*', null, MUST_EXIST);
        $student = core_user::get_user_by_username($studentuser, '*', null, MUST_EXIST);
        $course = $DB->get_record('course', ['shortname' => $courseshortname], '*', MUST_EXIST);
        $instance = $DB->get_record('enrol', ['courseid' => $course->id, 'enrol' => 'manual'], '*', MUST_EXIST);
        $enrolled = $DB->record_exists('user_enrolments', [
            'enrolid' => $instance->id,
            'userid' => $student->id,
        ]);
        $coursecontext = context_course::instance($course->id);
        $fs = get_file_storage();
        $file = $fs->get_file($coursecontext->id, 'course', 'summary', 0, '/', $filename);
        echo json_encode([
            'release' => $CFG->release,
            'version' => $CFG->version,
            'courseid' => (int)$course->id,
            'coursefullname' => $course->fullname,
            'studentid' => (int)$student->id,
            'enrolled' => $enrolled,
            'fileexist' => (bool)$file,
            'filesize' => $file ? $file->get_filesize() : 0,
            'filecontenthash' => $file ? $file->get_contenthash() : '',
            'coursecontextid' => (int)$coursecontext->id,
            'fileurl' => $CFG->wwwroot . '/pluginfile.php/' . $coursecontext->id . '/course/summary/0/' . $filename,
        ]);
        break;

    case 'scheduled-runtime':
        $since = (int)($argv[2] ?? 0);
        echo $DB->count_records_select('task_scheduled', 'lastruntime >= :since', ['since' => $since]);
        break;

    default:
        fwrite(STDERR, "Unknown command\n");
        exit(2);
}
