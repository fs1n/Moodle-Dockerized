<?php

use PHPUnit\Framework\TestCase;

class WorkflowTest extends TestCase
{
    public function testScheduledVersionCheckWorkflowExists()
    {
        $workflowPath = __DIR__ . '/../.github/workflows/scheduled-version-check.yml';
        $this->assertFileExists($workflowPath, 'Scheduled version check workflow should exist');
    }

    public function testScheduledVersionCheckWorkflowHasMinimalPermissions()
    {
        $workflowPath = __DIR__ . '/../.github/workflows/scheduled-version-check.yml';
        $content = file_get_contents($workflowPath);

        $this->assertStringContainsString('permissions:', $content, 'Workflow should have a permissions section');
        $this->assertStringContainsString('contents: read', $content, 'Workflow should only read contents');
        $this->assertStringContainsString('issues: write', $content, 'Workflow should be able to write issues');
        $this->assertStringNotContainsString('contents: write', $content, 'Workflow must not write contents');
    }

    public function testScheduledVersionCheckUsesTheUpdateScriptAndDoesNotPush()
    {
        $workflowPath = __DIR__ . '/../.github/workflows/scheduled-version-check.yml';
        $content = file_get_contents($workflowPath);

        $this->assertStringContainsString('./scripts/update-versions.sh check', $content,
            'Workflow should use the version script');
        $this->assertStringNotContainsString('git push', $content, 'Workflow must not push');
        $this->assertStringNotContainsString('Commit badge updates', $content,
            'Workflow must not commit README badges');
    }

    public function testScheduledVersionCheckManualRunsReportByDefault()
    {
        $workflowPath = __DIR__ . '/../.github/workflows/scheduled-version-check.yml';
        $content = file_get_contents($workflowPath);

        $this->assertStringContainsString('post_issue:', $content, 'Manual runs should have a post_issue input');
        $this->assertMatchesRegularExpression('/post_issue:.*?default: false/s', $content,
            'Manual runs should default to report only');
        $this->assertStringContainsString("context.eventName === 'schedule'", $content,
            'Scheduled runs should post the issue');
        $this->assertStringContainsString('Report only', $content,
            'Manual runs should report the issue they would post');
    }

    public function testPullRequestWorkflowOnlyRunsPhpUnit()
    {
        $workflowPath = __DIR__ . '/../.github/workflows/test-and-update.yml';
        $content = file_get_contents($workflowPath);

        $this->assertStringContainsString('pull_request:', $content, 'Workflow should run on pull requests');
        $this->assertStringContainsString('Run PHPUnit tests', $content, 'Pull requests should run PHPUnit');
        $this->assertStringContainsString("if: github.event_name == 'pull_request'", $content,
            'The PHPUnit job should be limited to pull requests');
        $this->assertStringContainsString("if: github.event_name == 'workflow_dispatch'", $content,
            'The update job should be manual only');
        $this->assertStringContainsString('Run the install test on the updated files', $content,
            'The install test should run on updated files during a manual run');
    }

    public function testManualUpdateAppliesVersionsBeforeTestingAndCreatingPullRequest()
    {
        $workflowPath = __DIR__ . '/../.github/workflows/test-and-update.yml';
        $content = file_get_contents($workflowPath);

        $apply = strpos($content, 'Apply the requested versions with the update script');
        $test = strpos($content, 'Run the install test on the updated files');
        $pullRequest = strpos($content, 'Create Pull Request');

        $this->assertNotFalse($apply, 'The manual workflow should apply requested versions');
        $this->assertNotFalse($test, 'The manual workflow should run the install test');
        $this->assertNotFalse($pullRequest, 'The manual workflow should create a pull request');
        $this->assertLessThan($test, $apply, 'Versions should be applied before the install test');
        $this->assertLessThan($pullRequest, $test, 'The install test should pass before the pull request is created');
    }

    public function testVersionExtractionWorks()
    {
        $dockerfilePath = __DIR__ . '/../Dockerfile';
        $content = file_get_contents($dockerfilePath);

        preg_match('/php(\d+\.\d+)/', $content, $phpMatches);
        $this->assertNotEmpty($phpMatches, 'Should be able to extract PHP version from Dockerfile');

        preg_match('/stable(\d+)/', $content, $moodleMatches);
        $this->assertNotEmpty($moodleMatches, 'Should be able to extract Moodle version from Dockerfile');
    }

    public function testVersionBadgesExistAndMatchTheDockerfile()
    {
        $readmePath = __DIR__ . '/../README.md';
        $content = file_get_contents($readmePath);

        $this->assertStringContainsString('![PHP Version]', $content, 'README should contain PHP version badge');
        $this->assertStringContainsString('![Moodle Version]', $content, 'README should contain Moodle version badge');
        $this->assertStringContainsString('![Database Support]', $content, 'README should contain database support badge');

        $this->assertStringContainsString('https://img.shields.io/badge/PHP-', $content, 'PHP badge should use shields.io');
        $this->assertStringContainsString('https://img.shields.io/badge/Moodle-', $content, 'Moodle badge should use shields.io');
        $this->assertStringContainsString('https://img.shields.io/badge/Database-', $content, 'Database badge should use shields.io');

        $dockerfileContent = file_get_contents(__DIR__ . '/../Dockerfile');

        preg_match('/php(\d+\.\d+)/', $dockerfileContent, $phpMatches);
        $this->assertNotEmpty($phpMatches, 'Should find the PHP version in the Dockerfile');
        $this->assertStringContainsString("PHP-{$phpMatches[1]}-blue", $content,
            "README PHP badge should show the current PHP version {$phpMatches[1]}");

        preg_match('/stable(\d+)/', $dockerfileContent, $moodleMatches);
        $this->assertNotEmpty($moodleMatches, 'Should find the Moodle version in the Dockerfile');
        $code = (int)$moodleMatches[1];
        $display = intdiv($code, 100) . '.' . ($code % 100);
        $this->assertStringContainsString("Moodle-{$display}-green", $content,
            "README Moodle badge should show the current Moodle release {$display}");
    }

    public function testReadmeTextVersionsMatchTheDockerfile()
    {
        $readme = file_get_contents(__DIR__ . '/../README.md');
        $dockerfile = file_get_contents(__DIR__ . '/../Dockerfile');

        preg_match('/php(\d+\.\d+)/', $dockerfile, $phpMatches);
        $this->assertNotEmpty($phpMatches, 'Should find the PHP version in the Dockerfile');

        preg_match('/stable(\d+)/', $dockerfile, $moodleMatches);
        $this->assertNotEmpty($moodleMatches, 'Should find the Moodle version in the Dockerfile');
        $code = (int)$moodleMatches[1];
        $display = intdiv($code, 100) . '.' . ($code % 100);

        $this->assertStringContainsString(
            "The image contains Moodle {$display} and PHP {$phpMatches[1]}.",
            $readme,
            'README text should name the current Moodle and PHP versions'
        );
        $this->assertStringContainsString("ghlix/moodle-dockerized:v{$display}", $readme,
            'README release tag should follow the current Moodle release');
    }

    public function testPullRequestWorkflowReadsPhpVersionFromTheDockerfile()
    {
        $content = file_get_contents(__DIR__ . '/../.github/workflows/test-and-update.yml');

        $this->assertStringContainsString('Read the PHP version from the Dockerfile', $content,
            'The PHPUnit job should read the PHP version from the Dockerfile');
        $this->assertStringContainsString('php-version: ${{ steps.dockerfile.outputs.php }}', $content,
            'setup-php should use the version read from the Dockerfile');
        $this->assertStringNotContainsString("php-version: '8.4'", $content,
            'The PHPUnit job should not pin a PHP version');
    }

    public function testUpdateScriptHasNoOldFallbackRulesOrRemovedCommands()
    {
        $scriptPath = __DIR__ . '/../scripts/update-versions.sh';
        $content = file_get_contents($scriptPath);

        $this->assertStringNotContainsString('update-bleeding-edge', $content,
            'The removed update-bleeding-edge command should not come back');
        $this->assertStringNotContainsString('get_bleeding_edge', $content,
            'The removed bleeding edge helpers should not come back');
        $this->assertStringNotContainsString('Default to 8.3', $content,
            'The script must not fall back to a hard-coded PHP version');
        $this->assertStringNotContainsString("stable404", $content,
            'The script must not fall back to a hard-coded Moodle version');
        $this->assertStringContainsString('git ls-remote --tags', $content,
            'Moodle versions should come from the Moodle tags');
        $this->assertStringContainsString('PHP version:', $content,
            'PHP versions should come from the Moodle release notes');
    }

    public function testReadmeDocumentsAllMoodleSettingsAndUpgradeNotes()
    {
        $readmePath = __DIR__ . '/../README.md';
        $content = file_get_contents($readmePath);

        $settings = [
            'MOODLE_DB_TYPE',
            'MOODLE_DB_HOST',
            'MOODLE_DB_PORT',
            'MOODLE_DB_NAME',
            'MOODLE_DB_USER',
            'MOODLE_DB_PASSWORD',
            'MOODLE_DB_PREFIX',
            'MOODLE_WWW_ROOT',
            'MOODLE_DATA_ROOT',
        ];

        foreach ($settings as $setting) {
            $this->assertStringContainsString($setting, $content, "README should document {$setting}");
            $this->assertStringContainsString("{$setting}_FILE", $content, "README should document {$setting}_FILE");
        }

        $this->assertStringContainsString('MySQL 8.4', $content, 'README should mention MySQL 8.4');
        $this->assertStringContainsString('MariaDB 11.4', $content, 'README should mention MariaDB 11.4');
        $this->assertStringContainsString('ghlix/moodle-dockerized:latest', $content,
            'README should mention the old image for the upgrade');
        $this->assertStringContainsString('## Upgrading from the old 4.4 image', $content,
            'README should document the tested upgrade from the old 4.4 image');
        $this->assertStringContainsString('### What the test did not cover', $content,
            'README should list what the upgrade test did not cover');
        $this->assertStringContainsString('60 days', $content,
            'README should explain that GitHub disables scheduled workflows after 60 days');
    }

    public function testComposerLicenseMatchesTheRepositoryLicense()
    {
        $composer = json_decode(file_get_contents(__DIR__ . '/../composer.json'), true);
        $this->assertSame('Apache-2.0', $composer['license'], 'composer.json should use Apache-2.0');
    }
}
