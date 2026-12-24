"""Check the normal-app AX package independently of the legacy test Runner."""
import json
import plistlib
from pathlib import PurePosixPath
import struct
import sys
import zipfile

def verify(path):
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        roots = {name.split('/')[1] for name in names
                 if name.startswith('Payload/') and len(name.split('/')) > 2
                 and name.split('/')[1].endswith('.app')}
        if len(roots) != 1:
            raise ValueError('Expected exactly one normal app.')
        prefix = 'Payload/' + roots.pop() + '/'
        info = plistlib.loads(archive.read(prefix + 'Info.plist'))
        if info.get('CFBundleIdentifier') != 'com.midori.airrec':
            raise ValueError('Unexpected app identifier.')
        if info.get('CFBundleShortVersionString') != '1.5.0' or str(info.get('CFBundleVersion')) != '53':
            raise ValueError('Unexpected AX app version.')
        if info.get('CFBundleDisplayName') != 'AirRec' or info.get('CFBundleName') != 'AirRec':
            raise ValueError('Unexpected app display name.')
        if info.get('CFBundleExecutable') != 'AirRec':
            raise ValueError('Unexpected app executable name.')
        if info.get('CallTapDirectOnly'):
            raise ValueError('Experimental direct connection marker must be absent.')
        if any('.appex/' in name or name.rstrip('/').endswith('.appex') for name in names):
            raise ValueError('The location standby app must not contain Helper extensions.')
        if info.get('UIBackgroundModes') != ['location']:
            raise ValueError('Only the location background mode may be declared.')
        if any(info.get(key) is not True for key in ('UIFileSharingEnabled', 'LSSupportsOpeningDocumentsInPlace')):
            raise ValueError('Files access for AirRec logs is not enabled.')
        if info.get('NSSupportsLiveActivities') is not True:
            raise ValueError('System progress display for long-running call-end intent is not enabled.')
        usage = info.get('NSLocationWhenInUseUsageDescription')
        if not isinstance(usage, str) or not all(word in usage for word in ('백그라운드', '저장', '전송')):
            raise ValueError('Location standby privacy explanation missing.')
        always = info.get('NSLocationAlwaysAndWhenInUseUsageDescription')
        if not isinstance(always, str) or not all(word in always for word in ('항상', '백그라운드', '저장', '전송')):
            raise ValueError('Optional Always location permission explanation missing.')
        location_keys = {'NSLocationWhenInUseUsageDescription', 'NSLocationAlwaysAndWhenInUseUsageDescription'}
        if any(key.startswith('NSMicrophone') or
               (key.startswith('NSLocation') and key not in location_keys) for key in info):
            raise ValueError('Unexpected microphone or extra location permission.')
        if prefix + 'moon.gif' not in names or archive.read(prefix + 'moon.gif')[:6] not in (b'GIF87a', b'GIF89a'):
            raise ValueError('Bundled contact GIF is missing or invalid.')
        icon = info.get('CFBundleIcons', {}).get('CFBundlePrimaryIcon', {})
        if icon.get('CFBundleIconName') != 'AppIcon':
            raise ValueError('App icon catalog missing.')
        metadata = [name for name in names if name.startswith(prefix+'Metadata.appintents/') and not name.endswith('/')]
        actions_path = prefix+'Metadata.appintents/extract.actionsdata'
        if actions_path not in metadata:
            raise ValueError('Shortcut intent metadata missing.')
        extracted = json.loads(archive.read(actions_path))
        actions = extracted['actions']
        expected_actions = {'WaitForAirRecordRecordingIntent', 'WaitForAirRecordCallEndIntent',
                            'WaitForAirRecordIncomingCallEndIntent', 'CheckAirRecordStatusIntent'}
        if set(actions) != expected_actions:
            raise ValueError('Expected recording confirmation, outgoing end, incoming end, and status Shortcut actions.')
        # App Intents metadata encodes Bool, the main app, and background mode as 1.
        background_bool = {
            'outputType': {'primitive': {'wrapper': {'typeIdentifier': 1}}},
            'allowedTargets': [{'type': 1}],
            'supportedModes': 1,
        }
        recording = actions['WaitForAirRecordRecordingIntent']
        if recording['title']['key'] != '녹음확인' or recording.get('parameters') or recording.get('openAppWhenRun'):
            raise ValueError('Expected a background 녹음확인 action without parameters.')
        recording_shortcuts = [shortcut for shortcut in extracted.get('autoShortcuts', [])
                               if shortcut.get('actionIdentifier') == 'WaitForAirRecordRecordingIntent']
        if len(recording_shortcuts) != 1 or recording_shortcuts[0]['shortTitle']['key'] != '녹음확인':
            raise ValueError('Expected one 녹음확인 App Shortcut.')
        outgoing_end = actions['WaitForAirRecordCallEndIntent']
        incoming_end = actions['WaitForAirRecordIncomingCallEndIntent']
        if outgoing_end['title']['key'] != '발신종료' or incoming_end['title']['key'] != '수신종료':
            raise ValueError('Unexpected call-end action titles.')
        required_protocols = {'Cancellable', 'LongRunning', 'ProgressReporting'}
        for action in (recording, outgoing_end, incoming_end):
            if any(action.get(key) != value for key, value in background_bool.items()):
                raise ValueError('Wait actions must return Bool in the main app in background mode.')
            protocols = {name.rsplit('.', 1)[-1] for name in action.get('systemProtocols', [])}
            if not required_protocols.issubset(protocols):
                raise ValueError('Wait actions must provide cancellable, long-running progress.')
        for action in (outgoing_end, incoming_end):
            parameters = action.get('parameters', [])
            if len(parameters) != 1 or parameters[0].get('name') != 'waitMinutes':
                raise ValueError('Expected one call-end waitMinutes parameter.')
            parameter = parameters[0]
            metadata = parameter.get('typeSpecificMetadata', [])
            defaults = dict(zip(metadata[::2], metadata[1::2]))
            if (parameter.get('title', {}).get('key') != '최대 대기 시간(분)' or
                    defaults.get('LNValueTypeSpecificMetadataKeyDefaultValue') != {'int': {'wrapper': 60}}):
                raise ValueError('Expected a call-end wait time in minutes with a 60-minute default.')
        status = actions['CheckAirRecordStatusIntent']
        if any(status.get(key) != value for key, value in background_bool.items()):
            raise ValueError('Status action must return Bool in the main app in background mode.')
        if status.get('systemProtocols') or status.get('parameters') or status.get('openAppWhenRun'):
            raise ValueError('Status action must be a short background action without parameters.')
        if status['title']['key'] != '상태확인':
            raise ValueError('Unexpected status action title.')
        shortcuts = archive.read(prefix+'Metadata.appintents/root.ssu.yaml')
        if any(name in shortcuts for name in
               (b'WaitForAirRecordOutgoingCallIntent', b'WaitForAirRecordIncomingCallIntent')):
            raise ValueError('A removed call-start App Shortcut is still registered.')
        if b'bundleIdentifier: com.midori.airrec' not in shortcuts or any(
                action.encode() not in shortcuts for action in expected_actions):
            raise ValueError('Expected recording confirmation, outgoing end, incoming end, and status App Shortcut registrations.')
        if any(name.endswith('embedded.mobileprovision') or '.xctest/' in name for name in names):
            raise ValueError('Profiles and XCTest plugins must not be distributed.')
        count = 0
        for name in names:
            if not name.startswith(prefix) or name.endswith('/'):
                continue
            binary = archive.read(name)
            if binary[:4] != b'\xcf\xfa\xed\xfe':
                continue
            if b'calltap_direct_connect' in binary:
                raise ValueError('Experimental direct connector must be absent.')
            if len(binary) < 32:
                raise ValueError('Truncated Mach-O.')
            _, cpu, _, _, commands, command_bytes, _, _ = struct.unpack_from('<8I', binary)
            if cpu != 0x100000c or commands > 4096 or command_bytes > len(binary)-32:
                raise ValueError('Unexpected architecture or invalid load commands.')
            offset, signed = 32, False
            for _ in range(commands):
                command, size = struct.unpack_from('<II', binary, offset)
                if size < 8 or offset+size > 32+command_bytes:
                    raise ValueError('Invalid Mach-O command size.')
                if command in (0xc, 0x80000018, 0x8000001f, 0x80000023):
                    name_offset = struct.unpack_from('<I', binary, offset+8)[0]
                    dependency = binary[offset+name_offset:offset+size].split(b'\0',1)[0]
                    if any(part in dependency for part in (b'XCTest',b'XCUIAutomation',b'Testing.framework')):
                        raise ValueError('An XCTest/testing library is linked.')
                if command == 0x1d:
                    signed = struct.unpack_from('<I', binary, offset+12)[0] > 0
                offset += size
            if not signed:
                raise ValueError('Unsigned embedded Mach-O: ' + PurePosixPath(name).name)
            count += 1
        if count < 1 or prefix+info['CFBundleExecutable'] not in names:
            raise ValueError('Main executable missing.')
        executable = archive.read(prefix + info['CFBundleExecutable'])
        if b'https://butz.bar/api/airrec/v1/diagnostics/index.php' not in executable:
            raise ValueError('Diagnostic API endpoint missing from app binary.')
        for marker in ('더 보기 버튼 확인', '통화 녹음 버튼 입력 수락', 'consents_to_ip_collection'):
            if marker.encode() not in executable:
                raise ValueError('Call button diagnostics or IP consent is missing from the app binary.')
        for key in (b'AirRecord.outgoingAlert.lastNotificationAt', b'AirRecord.incomingAlert.lastNotificationAt'):
            if key not in executable:
                raise ValueError('Call notification history is missing from the app binary.')
        print(f'PASS: AirRec 1.5.0 (53), button diagnostics, IP consent, diagnostic API, Files access, location standby permission, AppIcon, call notification history, recording confirmation, call-end and status Shortcut intents, Live Activity support, {count} signed arm64 binary(s), optional Always permission and contact GIF, no Helper/audio/microphone/direct connector/XCTest/profile.')

if __name__ == '__main__':
    verify(sys.argv[1])
