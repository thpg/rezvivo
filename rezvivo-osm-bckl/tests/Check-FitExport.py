"""Check FitExportTests fixtures using independent FIT decoders (no game/GPU)."""
from pathlib import Path
import sys
import fitdecode
import fitparse
from garmin_fit_sdk import Decoder, Stream


def close(actual, expected, tolerance=0.002):
    assert abs(actual - expected) <= tolerance, (actual, expected)


def dual_power_records(path):
    decoder = Decoder(Stream.from_file(str(path)))
    assert decoder.check_integrity(), path
    sdk, errors = Decoder(Stream.from_file(str(path))).read()
    assert not errors, errors
    field, = (f for f in sdk['field_description_mesgs'] if f['field_name'] == 'secondary_power')
    assert (field['fit_base_type_id'], field['units']) == (132, 'watts'), field
    sdk_values = [(r['timestamp'], r.get('power'), r.get('developer_fields', {}).get(field['key']))
                  for r in sdk['record_mesgs']]
    parsed = fitparse.FitFile(str(path), check_crc=True)
    parsed_values = [(r.get_value('timestamp'), r.get_value('power'), r.get_values().get('secondary_power'))
                     for r in parsed.get_messages('record')]
    with fitdecode.FitReader(str(path), check_crc=fitdecode.CrcCheck.RAISE) as reader:
        rows = [{f.name: f.value for f in r.fields} for r in reader
                if isinstance(r, fitdecode.FitDataMessage) and r.name == 'record']
    # fitparse returns naive UTC while the SDK and fitdecode may attach a UTC timezone.
    def utc_naive(values):
        return [(stamp.replace(tzinfo=None), primary, secondary) for stamp, primary, secondary in values]
    values = utc_naive(sdk_values)
    assert values == utc_naive(parsed_values)
    assert values == utc_naive([(r['timestamp'], r.get('power'), r.get('secondary_power')) for r in rows])
    return values


def check_fixture(path, elapsed, timer, work, laps, distance=None):
    if distance is None:
        distance = 500 if laps == 3 else 200
    assert Decoder(Stream.from_file(str(path))).check_integrity(), path
    sdk, errors = Decoder(Stream.from_file(str(path))).read()
    assert not errors, errors
    parsed = fitparse.FitFile(str(path), check_crc=True)
    parsed.parse()
    with fitdecode.FitReader(str(path), check_crc=fitdecode.CrcCheck.RAISE) as reader:
        frames = [f for f in reader if isinstance(f, fitdecode.FitDataMessage)]
    sessions = [
        sdk['session_mesgs'][0],
        next(parsed.get_messages('session')).get_values(),
        {f.name: f.value for f in next(x for x in frames if x.name == 'session').fields},
    ]
    for session in sessions:
        close(session['total_elapsed_time'], elapsed)
        close(session['total_timer_time'], timer)
        close(session['total_work'], work, 1)
        assert session['num_laps'] == laps, session
        close(session['total_distance'], distance)
    lap_messages = list(parsed.get_messages('lap'))
    assert len(lap_messages) == laps
    close(sum(x.get_value('total_timer_time') for x in lap_messages), timer)
    close(sum(x.get_value('total_elapsed_time') for x in lap_messages), elapsed)
    close(sum(x.get_value('total_work') for x in lap_messages), work, 2)
    records = list(parsed.get_messages('record'))
    stamps = [x.get_value('timestamp') for x in records]
    assert len(stamps) == len(set(stamps)), 'duplicate server telemetry keys'
    close(records[-1].get_value('distance'), distance)
    running = False
    for frame in frames:
        if frame.name == 'event' and frame.get_value('event') == 'timer':
            running = frame.get_value('event_type') == 'start'
        elif frame.name == 'record':
            assert running, 'telemetry emitted after stop and before resume'
    assert not running, 'missing final timer stop'
    if laps == 3:
        events = [m.get_values() for m in parsed.get_messages('event')]
        timers = [m for m in events if m['event'] == 'timer']
        assert [(m['event_type'], m['journal_elapsed_ms']) for m in timers] == [
            ('start', 0), ('stop_all', 20000), ('start', 30000),
            ('stop_all', 40400), ('start', 40450), ('stop_all', 60000)]
        assert any(m['target_power'] == 210 and m['journal_elapsed_ms'] == 40000 for m in events)
        assert any(m['target_power'] == 215 and m['journal_elapsed_ms'] == 40200 for m in events)
        assert [m['interval_index'] for m in events if m['event'] == 'workout_step'] == [1, 2, 3]
        close(lap_messages[0].get_value('total_timer_time'), 20)
        close(lap_messages[1].get_value('total_timer_time'), 10.4)
    print(f'PASS {path.name}: Garmin SDK + fitparse + fitdecode; {laps} laps, {timer}s timer, {work}J')


if __name__ == '__main__':
    directory = Path(sys.argv[1])
    check_fixture(directory / 'intervals.fit', 60, 49.95, 9052.5, 3)
    check_fixture(directory / 'legacy.fit', 20, 20, 3000, 1)
    check_fixture(directory / 'stationary.fit', 60, 60, 11400, 1, 0)
    check_fixture(directory / 'power-dropout.fit', 40, 30, 3800, 1, 200)
    check_fixture(directory / 'paused-coasting.fit', 40, 20, 3800, 1, 200)
    dual = dual_power_records(directory / 'dual-power.fit')
    assert [(p, s) for _, p, s in dual] == [(210,224), (210,0), (210,None), (None,218), (210,None)]
    legacy = fitparse.FitFile(str(directory / 'legacy.fit'))
    assert all(f.get_value('field_name') != 'secondary_power' for f in legacy.get_messages('field_description'))
    print('PASS simultaneous power, true zero, independent gaps, single-meter compatibility in three FIT decoders')
