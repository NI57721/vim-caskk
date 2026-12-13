vim9script

import autoload 'caskk.vim' as Caskk
import autoload 'caskk/scheme.vim' as scheme

final suite = themis#suite('public buffer lifecycle API')
const assert = themis#helper('assert')

def Setup(): list<number>
  const previous = bufnr('%')
  const number = bufadd('')
  bufload(number)
  execute 'noautocmd keepalt hide buffer ' .. number
  setlocal buftype=nofile noswapfile
  setline(1, '前後')
  cursor(1, 1)
  Caskk.RegisterInputScheme({name: 'lifecycle', consonants: {k: 'k'}, combinations: {a: 'a'}})
  return [previous, number]
enddef

def Cleanup(context: list<number>)
  execute 'noautocmd keepalt hide buffer ' .. context[0]
  execute 'silent! bwipeout! ' .. context[1]
enddef

def DisableCurrent()
  Caskk.Disable()
enddef

def EnableCurrent()
  Caskk.Enable('lifecycle')
enddef

suite.enable_and_disable_are_idempotent_and_restore_previous_mapping = (): void => {
  const context = Setup()
  defer Cleanup(context)
  inoremap <buffer> <silent> <nowait> k 旧
  const before = maparg('k', 'i', false, true)
  assert.equals(Caskk.IsEnabled(), false)
  Caskk.Enable('lifecycle')
  Caskk.Enable('lifecycle')
  assert.equals(Caskk.IsEnabled(), true)
  feedkeys("aka\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.Disable()
  Caskk.Disable()
  assert.equals(Caskk.IsEnabled(), false)
  const restored = maparg('k', 'i', false, true)
  assert.equals(restored.rhs, before.rhs)
  assert.equals(restored.silent, before.silent)
  assert.equals(restored.nowait, before.nowait)
  feedkeys("ak\<Esc>", 'xt')
  assert.equals(getline(1), '前か旧後')
}

suite.toggle_enables_then_disables_the_current_buffer_mapping = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({mappings: {"\<C-N>": 'NextCandidate'}})
  assert.equals(Caskk.IsEnabled(), false)
  Caskk.Toggle('lifecycle')
  assert.equals(Caskk.IsEnabled(), true)
  assert.equals(maparg('k', 'i', false, true).buffer, 1)
  assert.equals(maparg('<C-N>', 'i', false, true).buffer, 1)
  assert.equals(maparg('<Up>', 'i', false, true).buffer, 1)
  Caskk.Toggle('lifecycle')
  assert.equals(Caskk.IsEnabled(), false)
  assert.equals(empty(maparg('k', 'i', false, true)), true)
  assert.equals(empty(maparg('<C-N>', 'i', false, true)), true)
  assert.equals(empty(maparg('<Up>', 'i', false, true)), true)
}

suite.disable_during_insert_commits_reading_and_restores_native_input = (): void => {
  const context = Setup()
  defer Cleanup(context)
  inoremap <buffer> <F2> <ScriptCmd>DisableCurrent()<CR>
  Caskk.Enable('lifecycle')
  feedkeys("aKa\<F2>ka\<Esc>", 'xt')
  assert.equals(Caskk.IsEnabled(), false)
  assert.equals(getline(1), '前かka後')
  assert.equals(prop_list(1, {types: ['caskk_preedit']}), [])
  assert.equals(maparg('k', 'i'), '')
}

suite.enable_during_insert_accepts_input_at_the_current_position = (): void => {
  const context = Setup()
  defer Cleanup(context)
  inoremap <buffer> <F3> <ScriptCmd>EnableCurrent()<CR>
  feedkeys("a\<F3>Ka\<Esc>", 'xt')
  assert.equals(Caskk.IsEnabled(), true)
  assert.equals(getline(1), '前か後')
  assert.equals(prop_list(1, {types: ['caskk_preedit']}), [])
  Caskk.Disable()
}

suite.reenable_keeps_the_active_scheme_until_disabled = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.RegisterInputScheme({name: 'lifecycle-other', consonants: {k: 'n'}, combinations: {a: 'a'}})
  Caskk.Enable('lifecycle')
  Caskk.Enable('lifecycle-other')
  feedkeys("aka\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.Disable()
  Caskk.Enable('lifecycle-other')
  feedkeys("aka\<Esc>", 'xt')
  assert.equals(getline(1), '前かな後')
  Caskk.Disable()
}

suite.reregistered_scheme_is_used_after_disable_and_reenable = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Enable('lifecycle')
  feedkeys("aka\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.RegisterInputScheme({name: 'lifecycle', consonants: {k: 'n'}, combinations: {a: 'a'}})
  assert.equals(Caskk.IsEnabled(), false)
  Caskk.Enable('lifecycle')
  feedkeys("aka\<Esc>", 'xt')
  assert.equals(getline(1), '前かな後')
  Caskk.Disable()
}

suite.enable_state_is_buffer_local_and_wipeout_releases_it = (): void => {
  const first = Setup()
  defer Cleanup(first)
  Caskk.Enable('lifecycle')
  const second_number = bufadd('')
  bufload(second_number)
  execute 'noautocmd keepalt hide buffer ' .. second_number
  setlocal buftype=nofile noswapfile
  setline(1, '前後')
  try
    assert.equals(Caskk.IsEnabled(), false)
    assert.equals(Caskk.GetStatus(), {enabled: false, input_mode: '', state: ''})
    Caskk.Enable('lifecycle')
    Caskk.Disable()
    execute 'noautocmd keepalt hide buffer ' .. first[1]
    assert.equals(Caskk.IsEnabled(), true)
    assert.equals(Caskk.GetStatus(), {enabled: true, input_mode: 'Hiragana', state: 'Direct'})
    feedkeys("aka\<Esc>", 'xt')
    assert.equals(getline(1), '前か後')
  finally
    execute 'noautocmd keepalt hide buffer ' .. first[1]
    Caskk.Disable()
    execute 'silent! bwipeout! ' .. second_number
  endtry
  execute 'silent! bwipeout! ' .. first[1]
  assert.equals(Caskk.IsEnabled(), false)
  Caskk.Disable()
}

suite.unknown_scheme_preserves_existing_enable_state_and_mappings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Enable('lifecycle')
  const before = maparg('k', 'i', false, true)
  var caught = ''
  try
    Caskk.Enable('lifecycle-missing')
  catch
    caught = v:exception
  endtry
  assert.equals(caught, 'caskk: unknown input scheme: lifecycle-missing')
  assert.equals(Caskk.IsEnabled(), true)
  assert.equals(maparg('k', 'i', false, true), before)
  feedkeys("aka\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.Disable()
}

suite.specials_override_normal_rules_and_user_mappings_are_restored = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.RegisterInputScheme({name: 'lifecycle-special', consonants: {},
    combinations: {' ': 'a'}, specials: {' ': '間'}})
  inoremap <buffer> <Space> 旧
  Caskk.Enable('lifecycle-special')
  feedkeys("a\<Space>\<Esc>", 'xt')
  assert.equals(getline(1), '前間後')
  Caskk.Disable()
  assert.equals(maparg('<Space>', 'i'), '旧')
  Caskk.Enable('lifecycle')
  assert.equals(Caskk.IsEnabled(), true)
  Caskk.Disable()
  assert.equals(maparg('<Space>', 'i'), '旧')
}

suite.builtin_roman_converts_nasal_and_sokuon_input_without_registration = (): void => {
  const source = tempname()
  defer delete(source)
  writefile(['にほん /日本/', 'いt /行/'], source)
  for [keys, expected, reading] in [['Nihon ', '日本', 'にほん'], ['ITta', '行った', 'いった']]
    const context = Setup()
    try
      Caskk.Config({dictionaries: [{path: source, encoding: 'utf-8'}], candidate_popup: false,
        mappings: {"\<Space>": 'NextCandidate', "\<F10>": 'Commit'}})
      Caskk.Enable('roman')
      feedkeys('a' .. keys .. "\<F10>\<Esc>", 'xt')
      assert.equals(getline(1), '前' .. expected .. '後')
      normal! u
      assert.equals(getline(1), '前' .. reading .. '後')
      normal! u
      assert.equals(getline(1), '前後')
    finally
      Caskk.Disable()
      Caskk.Config({})
      Cleanup(context)
    endtry
  endfor
}

suite.builtin_azik_routes_extended_keys_in_insert_mode = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({})
  Caskk.Enable('azik')
  defer DisableCurrent()
  feedkeys("aKz;kp:\<Esc>", 'xt')
  assert.equals(getline(1), '前かんっこうー後')
}

suite.status_tracks_buffer_lifecycle_and_returns_independent_copies = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const disabled = {enabled: false, input_mode: '', state: ''}
  assert.equals(Caskk.GetStatus(), disabled)
  Caskk.Enable('lifecycle')
  var status = Caskk.GetStatus()
  assert.equals(status, {enabled: true, input_mode: 'Hiragana', state: 'Direct'})
  status.input_mode = 'Katakana'
  assert.equals(Caskk.GetStatus().input_mode, 'Hiragana')
  Caskk.Disable()
  assert.equals(Caskk.GetStatus(), disabled)
}

var modes: list<string> = []

def ResetConfig()
  Caskk.Config({})
enddef

def CaptureMode()
  modes->add(Caskk.GetStatus().input_mode)
enddef

suite.status_reports_current_and_retained_modes = (): void => {
  const context = Setup()
  defer Cleanup(context)
  defer ResetConfig()
  Caskk.Config({persist_input_mode: true, mappings: {"\<F1>": 'KatakanaMode',
    "\<F2>": 'HalfwidthKatakanaMode', "\<F3>": 'FullwidthAlphanumericMode',
    "\<F4>": 'AbbreviationMode'}})
  inoremap <buffer> <F8> <ScriptCmd>CaptureMode()<CR>
  Caskk.Enable('lifecycle')
  modes = []
  feedkeys("a\<F1>\<F8>\<Esc>", 'xt')
  assert.equals(Caskk.GetStatus(), {enabled: true, input_mode: 'Katakana', state: 'Direct'})
  feedkeys("a\<F2>\<F8>\<F3>\<F8>\<F4>\<F8>\<Esc>", 'xt')
  assert.equals(modes, ['Katakana', 'HalfwidthKatakana', 'FullwidthAlphanumeric', 'Abbreviation'])
}
