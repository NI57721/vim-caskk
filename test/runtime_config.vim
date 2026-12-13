vim9script

import autoload 'caskk.vim' as Caskk
import autoload 'caskk/config.vim' as configuration
import autoload 'caskk/user_state.vim' as user_state
import autoload 'caskk/user_state/runtime.vim' as user_runtime
import autoload 'caskk/dictionary/lookup.vim' as dictionary_lookup
import autoload 'caskk/session.vim' as session
import autoload 'caskk/input/mode.vim' as input_mode

final suite = themis#suite('public input configuration')
const assert = themis#helper('assert')

def RestoreRuntimeState(snapshot: user_state.Snapshot)
  user_runtime.Get().Restore(snapshot)
enddef

def Setup(): list<number>
  const previous = bufnr('%')
  const number = bufadd('')
  bufload(number)
  execute 'noautocmd keepalt hide buffer ' .. number
  setlocal buftype=nofile noswapfile
  setline(1, '前後')
  cursor(1, 1)
  Caskk.Config({})
  Caskk.RegisterInputScheme({name: 'configured', consonants: {k: 'k'}, combinations: {a: 'a'}})
  return [previous, number]
enddef

def Cleanup(context: list<number>)
  try
    Caskk.Disable()
    Caskk.Config({})
  finally
    execute 'noautocmd keepalt hide buffer ' .. context[0]
    execute 'silent! bwipeout! ' .. context[1]
  endtry
enddef

def RemoveGlobalArrowMappings()
  execute 'silent! iunmap <Up>'
  execute 'silent! iunmap <Down>'
enddef

def CaptureCurrentLine()
  g:caskk_captured_lines->add(getline(1))
enddef

def LargeDictionaryKey(number: number): string
  var value = number
  var suffix = ''
  for _ in range(4)
    suffix = nr2char(97 + (value % 26)) .. suffix
    value = value / 26
  endfor
  return 'key' .. suffix
enddef

def WriteLargeDictionary(path: string, candidate: string = '候補'): void
  final lines = [';; okuri-nasi entries.']
  for number in range(0, 7999)
    lines->add(printf('%s /%s%05d/', LargeDictionaryKey(number), candidate, number))
  endfor
  lines->add('か /新/')
  writefile(lines, path)
enddef

def WaitForDictionaryLoad(): void
  var waits = 0
  while Caskk.GetDictionaryLoadStatus().state ==# 'loading' && waits < 100
    sleep 10m
    waits += 1
  endwhile
enddef

suite.sticky_key_and_function_key_action_are_used_by_public_enable = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({sticky_key: ';', mappings: {"\<F10>": 'Commit'}})
  Caskk.Enable('configured')
  feedkeys("a;ka\<F10>ka\<Esc>", 'xt')
  assert.equals(getline(1), '前かか後')
  normal! u
  assert.equals(getline(1), '前か後')
  normal! u
  assert.equals(getline(1), '前後')
}

suite.mappings_accept_vim_keycode_expressions = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const actions = {"\<Space>": 'NextCandidate', "\<C-N>": 'NextCandidate', "\<C-P>": 'PreviousCandidate', "\<C-M>": 'Commit', q: 'OpenRegistration'}
  Caskk.Config({sticky_key: ';', mappings: actions})
  Caskk.Enable('configured')
  for key in ["\<Space>", "\<C-N>", "\<C-P>", "\<C-M>", 'q']
    assert.equals(maparg(key, 'i', false, true).buffer, 1)
  endfor
  feedkeys("a;ka\<C-M>\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
}

suite.special_continuation_precedes_a_convert_mapping_on_space = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.RegisterInputScheme({name: 'configured', consonants: {k: 'k'}, combinations: {a: 'a'},
    specials: {'z ': '　'}})
  Caskk.Config({sticky_key: ';', mappings: {"\<Space>": 'NextCandidate', "\<F10>": 'Commit'}})
  Caskk.Enable('configured')
  feedkeys("a;kaz \<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前か　後')
}

suite.ctrl_n_and_ctrl_p_navigate_candidates_through_configured_mappings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['か /蚊/家/化/'], dictionary)
  const actions = {"\<Space>": 'NextCandidate', "\<C-N>": 'NextCandidate', "\<C-P>": 'PreviousCandidate', "\<C-M>": 'Commit'}
  Caskk.Config({candidate_select_keys: [], sticky_key: ';', dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: actions})
  Caskk.Enable('configured')
  feedkeys("a;ka\<Space>\<C-N>\<C-P>\<C-M>\<Esc>", 'xt')
  assert.equals(getline(1), '前蚊後')
}

suite.large_dictionary_config_returns_before_indexing_and_publishes_when_complete = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const path = tempname()
  defer delete(path)
  WriteLargeDictionary(path)

  Caskk.Config({dictionaries: [{path: path, encoding: 'utf-8'}]})
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'loading')
  # No dictionary source was active, so this is an initial load.
  assert.equals(configuration.GetInput().dictionary_index.IsReady(), false)
  WaitForDictionaryLoad()
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'ready')
  const candidates = configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery('かな', ''))
  assert.equals(mapnew(candidates, (_, candidate) => candidate.text), [])
  assert.equals(configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery(LargeDictionaryKey(1), ''))[0].text,
    '候補00001')
}

suite.initial_load_publishes_completed_sources_before_a_large_later_source = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const early = tempname()
  const large = tempname()
  defer delete(early)
  defer delete(large)
  writefile(['か /先行候補/'], early)
  WriteLargeDictionary(large)

  Caskk.Config({dictionaries: [{path: early, encoding: 'utf-8'}, {path: large, encoding: 'utf-8'}]})
  var waits = 0
  while empty(configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery('か', '')))
      && Caskk.GetDictionaryLoadStatus().state ==# 'loading' && waits < 100
    sleep 10m
    waits += 1
  endwhile
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'loading')
  assert.equals(configuration.GetInput().dictionary_index.IsReady(), false)
  assert.equals(configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery('か', ''))[0].text,
    '先行候補')

  const active = session.Session.new(Caskk.GetInputScheme('configured'), '', {}, null_object,
    'か', true, '', {}, input_mode.HIRAGANA, true, configuration.GetInput().dictionary_index)
  const converted = active.StartConversion({}, user_state.State.new())
  assert.equals(converted[0].in_candidate, true)
  assert.equals(converted[0].text, '先行候補')

  const waiting = session.Session.new(Caskk.GetInputScheme('configured'), '', {}, null_object,
    '見つからない', true, '', {}, input_mode.HIRAGANA, true, configuration.GetInput().dictionary_index)
  const unavailable = waiting.StartConversion({}, user_state.State.new())
  assert.equals(unavailable[0].dictionary_loading, true)
  assert.equals(unavailable[0].registration_requested, false)
  WaitForDictionaryLoad()
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'ready')
}

suite.failed_later_source_keeps_completed_sources_from_the_initial_load = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const early = tempname()
  const later = tempname()
  defer delete(early)
  defer delete(later)
  writefile(['か /先行候補/'], early)
  WriteLargeDictionary(later)

  Caskk.Config({dictionaries: [{path: early, encoding: 'utf-8'}, {path: later, encoding: 'utf-8'}]})
  delete(later)
  WaitForDictionaryLoad()
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'error')
  assert.equals(configuration.GetInput().dictionary_index.IsReady(), true)
  assert.equals(configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery('か', ''))[0].text,
    '先行候補')
}

suite.async_dictionary_reload_keeps_bindings_and_future_sessions_use_the_new_index = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const original = tempname()
  const replacement = tempname()
  defer delete(original)
  defer delete(replacement)
  writefile(['か /蚊/家/'], original)
  WriteLargeDictionary(replacement)
  const mappings = {"\<Space>": 'NextCandidate', "\<C-N>": 'NextCandidate', "\<C-M>": 'Commit'}
  Caskk.Config({sticky_key: ';', dictionaries: [{path: original, encoding: 'utf-8'}], mappings: mappings})
  Caskk.Enable('configured')

  Caskk.Config({sticky_key: ';', dictionaries: [{path: replacement, encoding: 'utf-8'}], mappings: mappings})
  assert.equals(Caskk.IsEnabled(), true)
  assert.equals(maparg("\<Space>", 'i', false, true).buffer, 1)
  WaitForDictionaryLoad()
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'ready')
  const active = session.Session.new(Caskk.GetInputScheme('configured'), '', {}, null_object,
    '', true, '', {}, input_mode.HIRAGANA, true, configuration.GetInput().dictionary_index)
  active.Feed('K')
  active.Feed('a')
  const result = active.StartConversion({}, user_state.State.new())
  assert.equals(result[0].in_candidate, true)
  assert.equals(result[0].text, '新')
}

suite.latest_large_dictionary_config_request_replaces_an_earlier_pending_request = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const first = tempname()
  const second = tempname()
  defer delete(first)
  defer delete(second)
  WriteLargeDictionary(first, '旧候補')
  WriteLargeDictionary(second, '新候補')
  Caskk.Config({dictionaries: [{path: first, encoding: 'utf-8'}]})
  Caskk.Config({dictionaries: [{path: second, encoding: 'utf-8'}]})
  WaitForDictionaryLoad()
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'ready')
  const candidates = configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery(LargeDictionaryKey(1), ''))
  assert.equals(candidates[0].text, '新候補00001')
}

suite.failed_async_dictionary_reload_keeps_the_previous_dictionary = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const previous = tempname()
  const missing = tempname()
  defer delete(previous)
  defer delete(missing)
  writefile(['かな /仮名/'], previous)
  Caskk.Config({dictionaries: [{path: previous, encoding: 'utf-8'}]})
  WriteLargeDictionary(missing)
  Caskk.Config({dictionaries: [{path: missing, encoding: 'utf-8'}]})
  delete(missing)
  WaitForDictionaryLoad()
  assert.equals(Caskk.GetDictionaryLoadStatus().state, 'error')
  const candidates = configuration.GetInput().dictionary_index.Lookup(dictionary_lookup.CreateQuery('かな', ''))
  assert.equals(mapnew(candidates, (_, candidate) => candidate.text), ['仮名'])
}

suite.ctrl_n_and_ctrl_p_candidate_mappings_work_with_insert_arrow_mappings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  defer RemoveGlobalArrowMappings()
  writefile(['か /蚊/家/化/'], dictionary)
  inoremap <Up> <C-O>gk
  inoremap <Down> <C-O>gj
  inoremap <buffer> <F12> <ScriptCmd>CaptureCurrentLine()<CR>
  Caskk.Config({candidate_select_keys: [], sticky_key: ';', dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: {
    "\<Space>": 'NextCandidate', "\<C-N>": 'NextCandidate', "\<C-P>": 'PreviousCandidate', "\<C-M>": 'Commit'}})
  Caskk.Enable('configured')
  g:caskk_captured_lines = []
  feedkeys("a;ka\<Space>\<C-N>\<F12>\<C-P>\<F12>\<C-\>\<C-N>", 'xt')
  assert.equals(g:caskk_captured_lines, ['前家後', '前蚊後'])
  assert.equals(getline(1), '前蚊後')
  Caskk.Disable()
  assert.equals(maparg('<Up>', 'i', false, true).rhs, '<C-O>gk')
  assert.equals(maparg('<Down>', 'i', false, true).rhs, '<C-O>gj')
}

suite.mode_mappings_switch_between_modes_and_convert_abbreviations = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['apple /アップル/'], dictionary)
  const actions = {"\<F1>": 'KatakanaMode', "\<F2>": 'HalfwidthKatakanaMode',
    "\<F3>": 'FullwidthAlphanumericMode', "\<F4>": 'AbbreviationMode',
    "\<F5>": 'Commit', "\<Space>": 'NextCandidate'}
  Caskk.Config({dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: actions})
  Caskk.Enable('configured')
  feedkeys("a\<F1>ka\<F1>ka\<F2>ka\<F3>I like apples! Do you?\<F4>apple\<Space>\<F5>ka\<Esc>", 'xt')
  assert.equals(getline(1), '前カかｶＩ　ｌｉｋｅ　ａｐｐｌｅｓ！　Ｄｏ　ｙｏｕ？アップルｋａ後')
}

suite.abbreviation_mode_mapping_commits_candidate_and_switches_mode = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['か /蚊/', 'apple /アップル/'], dictionary)
  Caskk.Config({sticky_key: ';', dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: {
    '/': 'AbbreviationMode', "\<Space>": 'NextCandidate', "\<F10>": 'Commit'}})
  Caskk.Enable('configured')
  feedkeys("a;ka\<Space>/apple\<Space>\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前蚊アップル後')
}

suite.abbreviation_numeric_placeholders_convert_through_public_insert_mappings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['#:# /#0時#0分/'], dictionary)
  Caskk.Config({dictionaries: [{path: dictionary, encoding: 'utf-8'}], candidate_popup: false, mode_popup: false,
    mappings: {"\<F4>": 'AbbreviationMode', "\<Space>": 'NextCandidate', "\<F10>": 'Commit'}})
  Caskk.Enable('configured')
  feedkeys("a\<F4>12:34\<Space>\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前12時34分後')
}

suite.mode_actions_commit_modified_reading_in_the_target_kana_script = (): void => {
  const previous_state = user_runtime.Get().GetSnapshot()
  user_runtime.Get().Restore(user_state.State.new().GetSnapshot())
  defer RestoreRuntimeState(previous_state)
  for [key, action, expected] in [
    ["\<F1>", 'KatakanaMode', 'カ'],
    ["\<F2>", 'HalfwidthKatakanaMode', 'ｶ'],
  ]
    const context = Setup()
    try
      var mappings: dict<string> = {}
      mappings[key] = action
      Caskk.Config({sticky_key: ';', mappings: mappings})
      Caskk.Enable('configured')
      feedkeys("a;ka" .. key .. "ka\<Esc>", 'xt')
      assert.equals(getline(1), '前' .. expected .. 'か後')
      assert.equals(prop_list(1, {types: ['caskk_preedit']}), [])
    finally
      Cleanup(context)
    endtry
  endfor
}

suite.fullwidth_mode_action_commits_abbreviation_as_fullwidth_text = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const previous_state = user_runtime.Get().GetSnapshot()
  user_runtime.Get().Restore(user_state.State.new().GetSnapshot())
  defer RestoreRuntimeState(previous_state)
  Caskk.Config({register_mode_conversions: false, mappings: {
    "\<F3>": 'FullwidthAlphanumericMode', "\<F4>": 'AbbreviationMode'}})
  Caskk.Enable('configured')
  feedkeys("a\<F4>apple\<F3>pear\<Esc>", 'xt')
  assert.equals(getline(1), '前ａｐｐｌｅpear後')
  assert.equals(prop_list(1, {types: ['caskk_preedit']}), [])
}

suite.abbreviation_commit_restores_the_mode_active_before_abbreviation = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['apple /アップル/'], dictionary)
  const actions = {"\<F1>": 'KatakanaMode', "\<F2>": 'AbbreviationMode',
    "\<Space>": 'NextCandidate', "\<F3>": 'Commit'}
  Caskk.Config({dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: actions})
  Caskk.Enable('configured')
  feedkeys("a\<F1>\<F2>apple\<Space>\<F3>ka\<Esc>", 'xt')
  assert.equals(getline(1), '前アップルカ後')
}

suite.abbreviation_candidate_commit_by_following_input_does_not_leave_modified_preedit = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['apple /アップル/'], dictionary)
  Caskk.Config({dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: {
    "\<F2>": 'AbbreviationMode', "\<Space>": 'NextCandidate'}})
  Caskk.Enable('configured')
  feedkeys("a\<F2>apple\<Space>ka\<Esc>", 'xt')
  assert.equals(getline(1), '前アップルか後')
  assert.equals(prop_list(1, {types: ['caskk_preedit']}), [])
}

suite.katakana_modes_render_full_okuri_when_input_continues_after_automatic_conversion = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['ほs /欲/'], dictionary)
  Caskk.RegisterInputScheme({name: 'katakana-mode-okuri',
    consonants: {k: 'k', r: 'r', g: 'g', h: 'h', s: 's'},
    combinations: {a: 'a', e: 'e', i: 'i', o: 'o', u: 'u'}})
  Caskk.Config({sticky_key: ';', dictionaries: [{path: dictionary, encoding: 'utf-8'}],
    mappings: {"\<F1>": 'KatakanaMode'}})
  Caskk.Enable('katakana-mode-okuri')
  feedkeys("a\<F1>korega;ho;sii\<Esc>", 'xt')
  assert.equals(getline(1), '前コレガ欲シイ後')
}

suite.input_mode_resets_on_insertleave_by_default_and_can_be_preserved = (): void => {
  const context = Setup()
  defer Cleanup(context)
  for [options, second_output] in [
    [{}, 'か'],
    [{persist_input_mode: true}, 'カ'],
  ]
    Caskk.Config(extend(copy(options), {mappings: {"\<F1>": 'KatakanaMode'}}))
    Caskk.Enable('configured')
    feedkeys("a\<F1>ka\<Esc>aka\<Esc>", 'xt')
    assert.equals(getline(1), '前カ' .. second_output .. '後')
    Caskk.Disable()
    setline(1, '前後')
    cursor(1, 1)
  endfor
}

suite.input_mode_persists_across_toggle_only_when_configured = (): void => {
  const context = Setup()
  defer Cleanup(context)
  for [persist, expected] in [[true, 'カ'], [false, 'か']]
    Caskk.Config({persist_input_mode: persist, mappings: {"\<F1>": 'KatakanaMode'}})
    Caskk.Enable('configured')
    feedkeys("a\<F1>ka\<Esc>", "xt")
    Caskk.Toggle('configured')
    Caskk.Toggle('configured')
    feedkeys("aka\<Esc>", "xt")
    assert.equals(getline(1), '前カ' .. expected .. '後')
    Caskk.Disable()
    setline(1, '前後')
    cursor(1, 1)
  endfor
}

suite.config_copies_mappings_and_omitted_input_fields_reset_to_defaults = (): void => {
  const context = Setup()
  defer Cleanup(context)
  final mappings = {"\<F10>": 'Commit'}
  Caskk.Config({sticky_key: ';', mappings: mappings})
  mappings["\<F10>"] = 'PreviousCandidate'
  Caskk.Enable('configured')
  feedkeys("a;ka\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.Disable()
  Caskk.Config({highlight: {preedit: {cterm: 'bold'}}})
  Caskk.Enable('configured')
  assert.equals(maparg('<F10>', 'i'), '')
  feedkeys("a;ka\<Esc>", 'xt')
  assert.equals(getline(1), '前か;か後')
}

suite.config_update_releases_the_binding_and_next_enable_uses_new_settings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({sticky_key: ';', mappings: {"\<F10>": 'Commit'}})
  Caskk.Enable('configured')
  Caskk.Config({sticky_key: ':', mappings: {"\<F11>": 'Commit'}})
  assert.equals(Caskk.IsEnabled(), false)
  Caskk.Enable('configured')
  assert.equals(maparg('<F11>', 'i', false, true).buffer, 1)
  feedkeys("a:ka\<F11>\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.Disable()
  Caskk.Enable('configured')
  assert.equals(maparg('<F10>', 'i'), '')
  feedkeys("a:ka\<F11>\<Esc>", 'xt')
  assert.equals(getline(1), '前かか後')
}

suite.configuration_update_releases_bindings_in_every_buffer = (): void => {
  const first = Setup()
  const second = bufadd('')
  const configuration_buffer = bufadd('')
  bufload(second)
  bufload(configuration_buffer)
  try
    Caskk.Config({sticky_key: ';'})
    Caskk.Enable('configured')
    execute 'noautocmd keepalt hide buffer ' .. second
    setlocal buftype=nofile noswapfile
    setline(1, '前後')
    Caskk.Enable('configured')

    execute 'noautocmd keepalt hide buffer ' .. configuration_buffer
    Caskk.Config({sticky_key: ':'})
    assert.equals(bufnr('%'), configuration_buffer)
    assert.equals(Caskk.IsEnabled(), false)
    execute 'noautocmd keepalt hide buffer ' .. first[1]
    assert.equals(Caskk.IsEnabled(), false)
    assert.equals(maparg('k', 'i'), '')
  finally
    for number in [first[1], second]
      execute 'noautocmd keepalt hide buffer ' .. number
      Caskk.Disable()
    endfor
    execute 'noautocmd keepalt hide buffer ' .. first[0]
    execute 'silent! bwipeout! ' .. first[1]
    execute 'silent! bwipeout! ' .. second
    execute 'silent! bwipeout! ' .. configuration_buffer
  endtry
}

suite.invalid_input_types_keys_and_actions_preserve_all_previous_settings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({sticky_key: ';', mappings: {"\<F10>": 'Commit'}, highlight: {preedit: {cterm: 'bold'}}})
  const before = hlget('CaskkPreedit')
  for options in [
    {sticky_key: 1}, {sticky_key: []}, {sticky_key: 'two'},
    {sticky_key: '<NotAKey>'}, {mappings: []}, {mappings: {"\<F10>": 1}},
    {keyboard_layout: 1}, {keyboard_layout: 'UK'},
    {keyboard_layout_overrides: []},
    {keyboard_layout_overrides: {1: '??'}},
    {keyboard_layout_overrides: {1: 2}},
    {keyboard_layout_overrides: {1: '?', 2: '?'}},
    {mappings: {"\<F10>": 'MissingAction'}}, {mappings: {'<F10>': 'Commit'}},
    {mappings: {s: 'Convert'}}, {mappings: {s: 'ShowCompletion'}},
    {mappings: {'two': 'Commit'}},
    {mappings: {'<NotAKey>': 'Commit'}},
    {persist_input_mode: 'yes'},
    {undo_revert_to_reading: 'no'},
    {register_mode_conversions: 'yes'},
    {small_tsu_okuri_as_t: 'yes'},
    {registration_inline: 'yes'},
    {mode_popup: 'yes'},
    {mode_popup_labels: []},
    {mode_popup_labels: {unknown: 'x'}},
    {mode_popup_labels: {katakana: ''}},
    {mode_popup_labels: {katakana: 1}},
    {mode_popup_markers: []},
    {mode_popup_markers: {unknown: 'x'}},
    {mode_popup_markers: {modified: 1}},
    {mode_popup_time: -1},
    {mode_popup_time: '1000'},
    {sticky_key: ':', highlight: []}, {highlight: {preedit: []}},
    {highlight: {preedit: {cterm: 1}}},
  ]
    var caught = ''
    try
      Caskk.Config(options)
    catch
      caught = v:exception
    endtry
    assert.equals(stridx(caught, 'caskk: invalid configuration:'), 0)
    assert.equals(hlget('CaskkPreedit'), before)
  endfor
  Caskk.Enable('configured')
  feedkeys("a;ka\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
}

suite.register_mode_conversions_defaults_on_and_can_be_disabled = (): void => {
  Caskk.Config({})
  assert.equals(configuration.GetInput().register_mode_conversions, true)
  Caskk.Config({register_mode_conversions: false})
  assert.equals(configuration.GetInput().register_mode_conversions, false)
}

suite.undo_revert_to_reading_defaults_on_and_can_be_disabled = (): void => {
  Caskk.Config({})
  assert.equals(configuration.GetUndoRevertToReading(), true)
  Caskk.Config({undo_revert_to_reading: false})
  assert.equals(configuration.GetUndoRevertToReading(), false)
}

suite.disabling_reading_restore_uses_one_undo_for_the_conversion = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['か /蚊/'], dictionary)
  setline(1, '')
  Caskk.Config({dictionaries: [{path: dictionary, encoding: 'utf-8'}], undo_revert_to_reading: false,
    mappings: {"\<Space>": 'NextCandidate', "\<F10>": 'Commit'}})
  Caskk.Enable('configured')
  feedkeys("aKa\<Space>\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '蚊')
  normal! u
  assert.equals(getline(1), '')
  execute "normal! \<C-r>"
  assert.equals(getline(1), '蚊')
}

suite.invalid_highlight_color_does_not_replace_input_settings = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({sticky_key: ';', mappings: {"\<F10>": 'Commit'}})
  const before = hlget('CaskkPreedit')
  var caught = ''
  try
    Caskk.Config({sticky_key: ':', mappings: {"\<F11>": 'Commit'},
      highlight: {preedit: {ctermfg: 'caskk-invalid-color'}}})
  catch
    caught = v:exception
  endtry
  assert.equals(stridx(caught, 'caskk: invalid configuration:'), 0)
  assert.equals(hlget('CaskkPreedit'), before)
  Caskk.Enable('configured')
  assert.equals(maparg('<F11>', 'i'), '')
  feedkeys("a;ka\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
}

suite.named_sticky_key_and_explicit_enter_action_use_real_keycodes = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({sticky_key: '<F9>', mappings: {"\<CR>": 'Commit'}})
  Caskk.Enable('configured')
  feedkeys("a\<F9>ka\<CR>ka\<Esc>", 'xt')
  assert.equals(getline(1, '$'), ['前かか後'])
}

suite.small_tsu_dictionary_prefix_is_enabled_by_default_and_can_be_disabled = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const path = tempname()
  defer delete(path)
  writefile([';; okuri-ari entries.', 'こt /濃/', 'けx /標準/', 'けt /蹴/', 'あt /明/',
    ';; okuri-nasi entries.', 'あ /亜/', 'け /毛/', 'こ /個/'], path)
  Caskk.RegisterInputScheme({name: 'small-tsu-prefix', consonants: {k: 'k'}, combinations: {q: 'e*Tte'}})

  for [options, expected] in [
    [{dictionaries: [{path: path, encoding: 'utf-8'}]}, '前蹴って後'],
    [{dictionaries: [{path: path, encoding: 'utf-8'}], small_tsu_okuri_as_t: false}, '前標準って後'],
  ]
    setline(1, '前後')
    cursor(1, 1)
    Caskk.Config(options)
    Caskk.Enable('small-tsu-prefix')
    feedkeys("aKQ\<C-\>\<C-N>", 'xt')
    assert.equals(getline(1), expected)
    Caskk.Disable()
  endfor
}

suite.keyboard_layout_config_maps_shifted_number_row_to_okuri_boundary = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const path = tempname()
  defer delete(path)
  writefile(['けt /蹴/'], path)
  Caskk.RegisterInputScheme({name: 'layout-okuri', consonants: {k: 'k'},
    combinations: {1: 'e*Tte', 2: 'e*Tte'}})
  Caskk.Config({keyboard_layout: 'US', dictionaries: [{path: path, encoding: 'utf-8'}]})
  Caskk.Enable('layout-okuri')
  cursor(1, 1)
  feedkeys("ak!\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前蹴って後')
  Caskk.Disable()

  setline(1, '前後')
  Caskk.Config({keyboard_layout: 'JIS', dictionaries: [{path: path, encoding: 'utf-8'}]})
  Caskk.Enable('layout-okuri')
  cursor(1, 1)
  feedkeys("ak\"\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前蹴って後')
}

suite.shifted_number_symbols_with_latent_boundaries_are_safe_as_standalone_input = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.RegisterInputScheme({name: 'standalone-shifted', consonants: {}, combinations: {
    4: 'e*Tte', 5: 'o*si', 6: 'u*ka', 7: 'u*to', 8: 'a*si', 9: 'a*ri', 0: 'a*na'}})
  Caskk.Config({keyboard_layout: 'US'})
  Caskk.Enable('standalone-shifted')
  feedkeys("a1$%^&*()\<Esc>", 'xt')
  assert.equals(getline(1), '前1$%^&*()後')
}

suite.backspace_keeps_public_sticky_vowel_input_modified_and_convertible = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['あいうえ /読み/'], dictionary)
  Caskk.RegisterInputScheme({name: 'vowel-preedit', consonants: {},
    combinations: {a: 'a', i: 'i', u: 'u', e: 'e', o: 'o'}})
  Caskk.Config({sticky_key: ';', keyboard_layout: 'US', dictionaries: [{path: dictionary, encoding: 'utf-8'}], mappings: {
    "\<Space>": 'NextCandidate', "\<F10>": 'Commit', "\<BS>": 'DeleteUserEntry'}})
  Caskk.Enable('vowel-preedit')
  feedkeys("a;aiueo\<BS>\<Space>\<F10>\<Esc>", 'xt')
  assert.equals(getline(1), '前読み後')
}

suite.keyboard_layout_override_replaces_one_shifted_symbol_through_public_config = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const path = tempname()
  defer delete(path)
  writefile(['けt /蹴/'], path)
  Caskk.RegisterInputScheme({name: 'layout-override-okuri', consonants: {k: 'k'},
    combinations: {1: 'e*Tte', 2: 'e*Tte'}})
  var overrides = {1: '?'}
  Caskk.Config({keyboard_layout: 'US', keyboard_layout_overrides: overrides, dictionaries: [{path: path, encoding: 'utf-8'}]})
  overrides['1'] = '!'
  Caskk.Enable('layout-override-okuri')
  cursor(1, 1)
  feedkeys("ak?\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前蹴って後')
}

suite.numeric_conversion_offers_roman_numerals_with_the_standard_dictionary_templates = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const snapshot = user_runtime.Get().GetSnapshot()
  defer RestoreRuntimeState(snapshot)
  user_runtime.Get().Restore(user_state.State.new().GetSnapshot())
  const path = tempname()
  defer delete(path)
  const source = ['# /#1/#3/#2/＃;number/#0/#8/#4/#5/']
  writefile(source, path)
  Caskk.Config({candidate_select_keys: [], dictionaries: [{path: path, encoding: 'utf-8'}], registration_auto: false, mode_popup: false,
    mappings: {q: 'AbbreviationMode', "\<Space>": 'NextCandidate', "\<CR>": 'Commit'}})
  Caskk.Enable('configured')
  # #0 and #8 both render as 12, so they share a candidate row.
  feedkeys('aq12' .. repeat("\<Space>", 8) .. "\<CR>\<Esc>", 'xt')
  assert.equals(getline(1), '前XII後')
  assert.equals(readfile(path), source)
}


suite.keep_preedit_configuration_defaults_resets_and_rejects_nonbool_atomically = (): void => {
  Caskk.Config({})
  assert.equals(configuration.GetInput().keep_preedit_on_backspace, true)
  Caskk.Config({keep_preedit_on_backspace: false})
  for invalid in [0, 1, 'true', [], {}, v:none]
    try
      Caskk.Config({keep_preedit_on_backspace: invalid})
      assert.fail('accepted nonbool')
    catch /keep_preedit_on_backspace must be a bool/
    endtry
    assert.equals(configuration.GetInput().keep_preedit_on_backspace, false)
  endfor
  Caskk.Config({})
  assert.equals(configuration.GetInput().keep_preedit_on_backspace, true)
}

suite.empty_preedit_backspace_consumes_only_one_extra_key = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Enable('configured')
  feedkeys("akaKa\<BS>\<BS>ka\<Esc>", 'xt')
  assert.equals(getline(1), '前かか後')
}


suite.disabled_retention_restores_native_backspace_after_last_character = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({keep_preedit_on_backspace: false})
  Caskk.Enable('configured')
  feedkeys("akaKa\<BS>\<BS>ka\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
}

suite.retention_changes_reset_input_bindings_and_identical_settings_do_not = (): void => {
  const context = Setup()
  defer Cleanup(context)
  assert.equals(configuration.ConfigureIncrementally({keep_preedit_on_backspace: false}), true)
  assert.equals(configuration.ConfigureIncrementally({keep_preedit_on_backspace: false}), false)
  assert.equals(configuration.ConfigureIncrementally({keep_preedit_on_backspace: true}), true)
}

suite.reconfigured_retention_applies_when_input_is_enabled_again = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Enable('configured')
  feedkeys("akaKa\<BS>\<Esc>", 'xt')
  assert.equals(getline(1), '前か後')
  Caskk.Config({keep_preedit_on_backspace: false})
  Caskk.Enable('configured')
  cursor(1, 1)
  feedkeys("aKa\<BS>\<BS>\<Esc>", 'xt')
  assert.equals(getline(1), 'か後')
}

suite.affix_readings_wait_for_explicit_conversion = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.RegisterInputScheme({name: 'configured', consonants: {m: 'm', t: 't', k: 'k'},
    combinations: {e: 'e', i: 'i'}})
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['み /身/', 'み> /御/', 'てき /敵/', '>てき /的/'], dictionary)
  inoremap <buffer> <F12> <ScriptCmd>CaptureCurrentLine()<CR>
  for [key, prefix, suffix] in [['1', ';mi1', ';1teki'], [';;', ';mi;;', ';;teki']]
    Caskk.Config({sticky_key: ';', affix_key: key, dictionaries: [{path: dictionary, encoding: 'utf-8'}],
      mode_popup: false, mappings: {"\<Space>": 'NextCandidate'}})
    Caskk.Enable('configured')
    for [keys, reading, candidate] in [[prefix, 'み>', '御'], [suffix, '>てき', '的']]
      setline(1, '前後')
      cursor(1, 1)
      g:caskk_captured_lines = []
      feedkeys('a' .. keys .. "\<F12>\<Space>\<F12>\<Esc>", 'xt')
      assert.equals(g:caskk_captured_lines, ['前' .. reading .. '後', '前' .. candidate .. '後'])
    endfor
    Caskk.Disable()
  endfor
}

suite.affix_key_preserves_literal_input_backspace_and_candidate_labels = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['か /蚊/', 'か> /御/', '>か /化/'], dictionary)
  const mappings = {"\<Space>": 'NextCandidate', "\<F4>": 'AbbreviationMode',
    "\<F5>": 'FullwidthAlphanumericMode'}
  Caskk.Config({sticky_key: ';', affix_key: '1', dictionaries: [{path: dictionary, encoding: 'utf-8'}],
    candidate_select_keys: ['1'], mode_popup: false, mappings: mappings})
  Caskk.Enable('configured')
  inoremap <buffer> <F12> <ScriptCmd>CaptureCurrentLine()<CR>
  g:caskk_captured_lines = []
  feedkeys("a1;ka1\<BS>\<F12>\<Space>1ka\<Esc>", 'xt')
  assert.equals(g:caskk_captured_lines, ['前1か後'])
  assert.equals(getline(1), '前1蚊か後')
  setline(1, '前後')
  cursor(1, 1)
  feedkeys("a\<F4>1\<CR>\<F5>1\<Esc>", 'xt')
  assert.equals(getline(1), '前1１後')
}

suite.double_sticky_affix_requires_consecutive_input_and_is_opt_in = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['か /蚊/', '>か /化/'], dictionary)
  const options = {sticky_key: ';', dictionaries: [{path: dictionary, encoding: 'utf-8'}], mode_popup: false,
    mappings: {"\<Space>": 'NextCandidate', "\<F8>": 'NextCompletion'}}
  Caskk.Config(options)
  Caskk.Enable('configured')
  feedkeys("a;;ka\<Space>\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前蚊後')
  setline(1, '前後')
  cursor(1, 1)
  Caskk.Config(extendnew(options, {affix_key: ';;'}))
  Caskk.Enable('configured')
  feedkeys("a;ka;\<F8>;\<Space>\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前蚊後')
}

suite.affix_configuration_rejects_invalid_keys_atomically = (): void => {
  const context = Setup()
  defer Cleanup(context)
  Caskk.Config({sticky_key: ';', affix_key: '1'})
  for options in [{affix_key: '1'}, {sticky_key: ';', affix_key: ';'},
      {sticky_key: ';', affix_key: ';;;'}, {sticky_key: ';', affix_key: 'ab'},
      {sticky_key: ';', affix_key: '<UnknownKey>'}, {sticky_key: ';', affix_key: 1},
      {sticky_key: '<F9>', affix_key: "\<F9>"}]
    var rejected = false
    try
      Caskk.Config(options)
    catch /^caskk: invalid configuration:/
      rejected = true
    endtry
    assert.equals(rejected, true)
    assert.equals(configuration.GetInput().affix_key, '1')
  endfor
  Caskk.Config({})
  assert.equals(configuration.GetInput().affix_key, '')
}

suite.affix_prefix_flushes_unfinished_spelling_and_yields_to_actions = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['かk> /御/', 'か /蚊/'], dictionary)
  const options = {sticky_key: ';', affix_key: '1', dictionaries: [{path: dictionary, encoding: 'utf-8'}],
    mode_popup: false, mappings: {"\<Space>": 'NextCandidate'}}
  Caskk.Config(options)
  Caskk.Enable('configured')
  feedkeys("a;kak1\<Space>\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前御後')
  setline(1, '前後')
  cursor(1, 1)
  Caskk.Config(extendnew(options, {mappings: {'1': 'NextCandidate'}}))
  Caskk.Enable('configured')
  feedkeys("a;ka1\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前蚊後')
}

suite.named_affix_key_uses_normal_vim_input_outside_preedit = (): void => {
  const context = Setup()
  defer Cleanup(context)
  const dictionary = tempname()
  defer delete(dictionary)
  writefile(['か> /御/'], dictionary)
  Caskk.Config({sticky_key: "\<F9>", affix_key: "\<F10>", dictionaries: [{path: dictionary, encoding: 'utf-8'}],
    mode_popup: false, mappings: {"\<Space>": 'NextCandidate'}})
  Caskk.Enable('configured')
  feedkeys("a\<F10>\<F9>ka\<F10>\<Space>\<C-\>\<C-N>", 'xt')
  assert.equals(getline(1), '前<F10>御後')
}

suite.candidate_selection_keys_default_to_empty = (): void => {
  try
    Caskk.Config({candidate_select_keys: ['1']})
    assert.equals(configuration.GetCandidateSelectKeys(), ['1'])
    Caskk.Config({})
    assert.equals(configuration.GetCandidateSelectKeys(), [])
  finally
    Caskk.Config({})
  endtry
}
