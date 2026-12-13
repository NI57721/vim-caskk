vim9script

import autoload 'caskk/scheme.vim' as scheme
import autoload 'caskk/insert.vim' as insert
import autoload 'caskk/session.vim' as session
import autoload 'caskk/user_state.vim' as user_state
import autoload 'caskk/input/keycode.vim' as keycode
import autoload 'caskk/input/mapping.vim' as mapping
import autoload 'caskk/input/mapping_state.vim' as mapping_state
import autoload 'caskk/input/mode.vim' as input_mode
import autoload 'caskk/presentation/candidate.vim' as candidate_view
import autoload 'caskk/presentation/mode_popup.vim' as mode_popup
import autoload 'caskk/presentation/registration_inline.vim' as registration_inline
import 'caskk/dictionary.vim' as dictionary
import autoload 'caskk/dictionary/index.vim' as dict_index
import 'caskk/registration.vim' as registration
import autoload 'caskk/registration/window.vim' as registration_window
import autoload 'caskk/registration/editor.vim' as registration_editor
import autoload 'caskk/registration/text.vim' as registration_text
import autoload 'caskk/registration/annotations.vim' as annotation_types
import autoload 'caskk/config.vim' as configuration
import autoload 'caskk/user_state/runtime.vim' as user_runtime
import autoload 'caskk/conversion.vim' as conversion
import autoload 'caskk/completion.vim' as completion
import 'caskk/reconversion.vim' as reconversion

const NATIVE_KEYS = ['<Left>', '<Right>', '<Up>', '<Down>', '<Home>', '<End>', '<CR>', '<Tab>', '<S-Tab>', '<BS>', '<C-H>', '<Del>', '<Nul>']
const INLINE_GUARD_KEYS = ['<C-A>', '<C-B>', '<C-D>', '<C-E>', '<C-F>', '<C-G>', '<C-H>', '<C-I>',
  '<C-J>', '<C-K>', '<C-L>', '<C-M>', '<C-N>', '<C-O>', '<C-P>', '<C-Q>', '<C-R>', '<C-S>',
  '<C-T>', '<C-U>', '<C-V>', '<C-W>', '<C-X>', '<C-Y>', '<C-Z>', '<S-Tab>', '<PageUp>',
  '<PageDown>', '<Insert>', '<F1>', '<F2>', '<F3>', '<F4>', '<F5>', '<F6>', '<F7>', '<F8>',
  '<F9>', '<F10>', '<F11>', '<F12>']

class EventState
  const enabled: bool
  const mode_name: string
  const active: dict<bool>

  def new(this.enabled, this.mode_name, this.active)
  enddef
endclass

# End inner states before ending the preedit that contains them.
const EVENT_END_ORDER = ['Completion', 'Conversion', 'Registration', 'Preedit']
const EVENT_START_ORDER = ['Preedit', 'Conversion', 'Completion', 'Registration']

def NotifyUserEvents(number: number, events: list<string>)
  for event in events
    const name = 'Caskk' .. event
    if !exists('#User#' .. name) && autocmd_get({event: 'User'})->indexof((_, entry) =>
        get(entry, 'bufnr', 0) > 0 ? entry.bufnr == number : name =~# glob2regpat(entry.pattern)) < 0
      continue
    endif
    const command = 'doautocmd <nomodeline> User ' .. name
    if bufnr('%') == number
      execute command
    else
      const windows = win_findbuf(number)
      if !empty(windows)
        win_execute(windows[0], command)
      endif
    endif
  endfor
enddef

export class Binding
  const _buffer: number
  const _compiled: scheme.CompiledScheme
  const _sticky: string
  const _affix_key: string
  const _entries: dict<dictionary.Entry>
  const _dictionary_index: dict_index.Database
  const _preferences: user_state.State
  const _actions: dict<string>
  const _keys: dict<string>
  const _native: dict<bool>
  const _registration_auto: bool
  const _small_tsu_okuri_as_t: bool
  const _keyboard_layout: string
  const _keyboard_layout_overrides: dict<string>
  const _persist_input_mode: bool
  const _keep_preedit_on_backspace: bool
  const _register_mode_conversions: bool
  const _mode_view: mode_popup.View
  const _inline_view: registration_inline.View
  const _reconversion_history: reconversion.History
  const _mappings = mapping_state.State.new()
  const _inline_mappings = mapping_state.State.new()
  const _candidate_mappings = mapping_state.State.new()
  const _delete_mappings = mapping_state.State.new()
  const _reconversion_mappings = mapping_state.State.new()
  var _completion_timer: number = -1
  var _completion_select: bool = false
  var _completion_search: completion.Search = null_object
  var _completion_editor: insert.Editor = null_object
  var _editor: insert.Editor = null_object
  var _enabled: bool = false
  var _event_depth: number = 0
  var _replaying_native_affix_key: bool = false
  var _registration_reply: dictionary.Candidate = null_object
  var _registration_ticket: number = 0
  var _initial_reading: string = ''
  var _split_registration_open: bool = false
  var _registration_window: registration_window.Window = null_object
  var _window_result: dictionary.Candidate = null_object
  var _window_closing: bool = false
  var _disable_after_registration: bool = false
  var _input_mode: string = input_mode.HIRAGANA
  var _registration_input: bool = false
  var _parent_registration_request: registration.Request
  var _annotation_request: registration.Request
  const _annotation: annotation_types.Completion = annotation_types.Completion.new()
  var _annotation_window: number = 0
  var _annotation_line: number = 0
  var _annotation_before: string = ''
  var _annotation_after: string = ''
  var _annotation_column: number = 0
  var _mode_marker: string = ''
  var _inline_editor: registration_editor.Editor = null_object
  var _disabled_during_inline_registration: bool = false
  var _delete_user_entry_pending: bool = false
  var _reconversion_pending: conversion.Candidates = null_object
  var _reconversion_record: reconversion.Record = null_object
  var _reconversion_start: list<number> = []

  def new(compiled: scheme.CompiledScheme, sticky_key: string = '',
      entries: dict<dictionary.Entry> = {}, preferences: user_state.State = null_object,
      actions: dict<string> = {}, initial_reading: string = '', registration_auto: bool = false,
      small_tsu_okuri_as_t: bool = true, keyboard_layout: string = '',
      keyboard_layout_overrides: dict<string> = {}, persist_input_mode: bool = false,
      register_mode_conversions: bool = true, dictionary_index: dict_index.Database = null_object,
      reconversion_history: reconversion.History = null_object, keep_preedit_on_backspace: bool = true, affix_key: string = '')
    this._buffer = bufnr('%')
    this._compiled = compiled
    this._sticky = sticky_key
    this._affix_key = affix_key
    this._entries = copy(entries)
    this._dictionary_index = dictionary_index
    this._preferences = preferences is null_object ? user_state.State.new() : preferences
    this._actions = mapnew(actions, (_, action) => mapping.NormalizeAction(action))
    this._initial_reading = initial_reading
    this._registration_auto = registration_auto
    this._small_tsu_okuri_as_t = small_tsu_okuri_as_t
    this._keyboard_layout = keyboard_layout
    this._keyboard_layout_overrides = copy(keyboard_layout_overrides)
    this._persist_input_mode = persist_input_mode
    this._register_mode_conversions = register_mode_conversions
    this._keep_preedit_on_backspace = keep_preedit_on_backspace
    this._mode_view = mode_popup.View.new()
    this._inline_view = registration_inline.View.new()
    this._reconversion_history = reconversion_history is null_object
      ? reconversion.History.new() : reconversion_history
    final tokens: dict<bool> = {}
    for key in keys(compiled.table.combinations)
      tokens[key] = true
    endfor
    for key in keys(compiled.table.consonants)
      for token in scheme.ConsonantKeys(key)
        tokens[token] = true
      endfor
    endfor
    for key in keys(compiled.table.symbols)
      for token in scheme.ConsonantKeys(key)
        tokens[token] = true
      endfor
    endfor
    for rule in compiled.specials
      for key in rule.keys
        tokens[key] = true
      endfor
    endfor
    for key in keys(tokens)
      if key =~# '^[a-z]$'
        tokens[toupper(key)] = true
      endif
    endfor
    if sticky_key != ''
      tokens[sticky_key] = true
    endif
    for key in keys(this._actions)
      tokens[key] = true
    endfor
    final lhs: dict<string> = {}
    for key in keys(tokens)
      lhs[key] = mapping.Lhs(key)
    endfor
    final native: dict<bool> = {}
    if affix_key !=# '' && affix_key !=# repeat(sticky_key, 2)
      const physical = mapping.Lhs(affix_key)
      if index(values(lhs), physical) < 0
        lhs[affix_key] = physical
        if strchars(affix_key) > 1
          native[affix_key] = true
        endif
      endif
    endif
    # Capture ordinary punctuation and letters too, so native insertion does
    # not bypass an active Preedit. Explicit named aliases keep precedence.
    for code in range(0x20, 0x7e)
      const key = nr2char(code)
      const physical = mapping.Lhs(key)
      if !has_key(lhs, key) && index(values(lhs), physical) < 0
        lhs[key] = physical
      endif
    endfor
    for key in NATIVE_KEYS
      const physical = mapping.Lhs(key)
      if index(values(lhs), physical) < 0
        lhs[key] = physical
        native[key] = true
      endif
    endfor
    this._keys = lhs
    this._native = native
  enddef

  def _EventState(): EventState
    const editing = this._editor isnot null_object
    const selecting = editing && this._editor.IsInCandidate()
    const mode_name = editing ? this._editor.GetInputMode() : this._input_mode
    return EventState.new(this.IsEnabled(), mode_name, {
      Preedit: editing && (this._editor.GetSnapshot().in_preedit || selecting),
      Conversion: selecting,
      Completion: editing && this._editor.IsCompletionVisible(),
      Registration: this._inline_editor isnot null_object || this._split_registration_open,
    })
  enddef

  def Observe(Operation: func())
    if this._registration_input || this._event_depth > 0
      Operation()
      return
    endif
    const before = this._EventState()
    this._event_depth += 1
    try
      Operation()
    finally
      this._event_depth -= 1
      this._NotifyChanges(before)
    endtry
  enddef

  def _NotifyChanges(before: EventState)
    const after = this._EventState()
    final events: list<string> = []
    for state in EVENT_END_ORDER
      if before.active[state] && !after.active[state]
        events->add(state .. 'End')
      endif
    endfor
    if !before.enabled && after.enabled
      events->add('Enable')
    endif
    if before.mode_name !=# after.mode_name
      events->add('InputModeChanged')
    endif
    for state in EVENT_START_ORDER
      if !before.active[state] && after.active[state]
        events->add(state .. 'Start')
      endif
    endfor
    if before.enabled && !after.enabled
      events->add('Disable')
    endif
    NotifyUserEvents(this._buffer, events)
  enddef

  def _CheckTarget()
    if bufnr('%') != this._buffer
      throw 'caskk: binding target must be the current buffer'
    endif
  enddef

  def _Restore()
    this._mappings.Restore()
  enddef

  def Enable()
    this._CheckTarget()
    if this._enabled
      this._disable_after_registration = false
      return
    endif
    if this._disabled_during_inline_registration
      this._enabled = true
      this._disabled_during_inline_registration = false
      this._RefreshInlinePopup()
      return
    endif
    const id = string(this._buffer)
    if has_key(bindings, id)
      throw 'caskk: current buffer already has an IME binding'
    endif
    try
      for key in sort(keys(this._keys))
        const lhs = this._keys[key]
        if this._mappings.Owns(lhs)
          throw 'caskk: duplicate physical mapping: ' .. key
        endif
        this._mappings.Install(lhs, this._InputMapping('DispatchInput', key))
      endfor
      bindings[id] = this
      this._enabled = true
      this._SyncCandidateMappings()
      execute 'autocmd caskk_input InsertEnter <buffer=' .. this._buffer .. '> OnInsertEnter(' .. this._buffer .. ')'
      execute 'autocmd caskk_input InsertCharPre <buffer=' .. this._buffer .. '> BeforeCharacter(' .. this._buffer .. ')'
      execute 'autocmd caskk_input CursorMovedI,TextChangedI,TextChangedP <buffer=' .. this._buffer .. '> MoveModePopup(' .. this._buffer .. ')'
      execute 'autocmd caskk_input InsertLeave <buffer=' .. this._buffer .. '> Leave(' .. this._buffer .. ')'
      execute 'autocmd caskk_input BufLeave,WinLeave <buffer=' .. this._buffer .. '> Leave(' .. this._buffer .. ', true)'
      execute 'autocmd caskk_input BufWipeout <buffer=' .. this._buffer .. '> Forget(' .. this._buffer .. ')'
      execute 'autocmd! caskk_reconversion_history * <buffer=' .. this._buffer
        .. '>'
      execute 'autocmd caskk_reconversion_history BufWipeout <buffer=' .. this._buffer
        .. '> call caskk#binding#ForgetReconversion(' .. this._buffer .. ')'
      const owner = get(reconversion_owners, id, null_object)
      if mode(1) =~# '^i' && this._editor is null_object
          && (owner is null_object || !owner.HasActiveReconversion())
        this.Enter()
      endif
    catch
      const reason = v:exception
      execute 'autocmd! caskk_input * <buffer=' .. this._buffer .. '>'
      this._candidate_mappings.Restore()
      this._Restore()
      if has_key(bindings, id)
        remove(bindings, id)
      endif
      this._enabled = false
      this._mode_view.Close()
      this._CloseInlineInput()
      throw reason
    endtry
  enddef

  def EnablePublic(Initialize: func())
    const was_enabled = this.IsEnabled()
    this.Enable()
    try
      Initialize()
    catch
      const reason = v:exception
      if !was_enabled
        this.Disable()
      endif
      throw reason
    endtry
    reconversion_owners[string(this._buffer)] = this
  enddef

  def Disable(force: bool = false)
    if !this._enabled
      return
    endif
    this._CheckTarget()
    if !force && this._inline_editor isnot null_object
      this._CommitInlineComposition()
      this._enabled = false
      this._disabled_during_inline_registration = true
      this._mode_view.Close()
      return
    endif
    this._DisableCompletely()
  enddef

  def _DisableCompletely()
    this._disable_after_registration = false
    if this.HasActiveReconversion()
      this._DisableForReconversion()
      return
    endif
    if this._registration_window isnot null_object
      this.SubmitRegistrationWindow(this._registration_window.buffer, true)
    endif
    try
      this.Leave(true)
    finally
      this._ClearRegistrationReply()
      execute 'autocmd! caskk_input * <buffer=' .. this._buffer .. '>'
      const id = string(this._buffer)
      if has_key(reconversion_owners, id) && reconversion_owners[id].HasActiveReconversion()
        reconversion_owners[id].PrepareForBindingDisable(this)
      endif
      this._Restore()
      remove(bindings, id)
      this._enabled = false
      this._mode_view.Close()
      this._CloseInlineInput()
    endtry
  enddef

  def _DisableForReconversion()
    execute 'autocmd! caskk_input * <buffer=' .. this._buffer .. '>'
    const id = string(this._buffer)
    this._candidate_mappings.Restore()
    this._Restore()
    remove(bindings, id)
    this._enabled = false
    this._mode_view.Close()
    this._CloseInlineInput()
    this._InstallReconversionActionMappings()
    this._SyncCandidateMappings()
    execute 'autocmd caskk_reconversion InsertLeave,BufLeave,WinLeave <buffer='
      .. this._buffer .. '> call caskk#binding#CancelReconversion(' .. this._buffer .. ')'
    execute 'autocmd caskk_reconversion InsertCharPre <buffer=' .. this._buffer
      .. '> BeforeReconversionCharacter(' .. this._buffer .. ')'
    execute 'autocmd caskk_reconversion BufWipeout <buffer=' .. this._buffer
      .. '> call caskk#binding#ForgetReconversion(' .. this._buffer .. ')'
  enddef

  def _InstallReconversionActionMappings()
    for [key, action] in items(this._actions)
      if action !=# 'NextCandidate' && action !=# 'Commit'
          && (empty(candidate_view.PageKeys()) || index(['PreviousCandidate', 'TogglePin',
            'ToggleDemote', 'DeleteUserEntry'], action) < 0)
        continue
      endif
      const lhs = this._keys[key]
      this._reconversion_mappings.Install(lhs, this._InputMapping('ReconversionInput', key))
    endfor
  enddef

  def _FinishDeferredDisable()
    if this._disabled_during_inline_registration || this._disable_after_registration
      this._disabled_during_inline_registration = false
      this._DisableCompletely()
    endif
  enddef

  def _Record(results: list<session.Result>)
    var requested = false
    var committed_conversion = false
    for result in results
      if !empty(result.unhandled)
        throw 'caskk: native handling of unhandled input is not connected'
      endif
      requested = requested || result.registration_requested
      if result.dictionary_loading
        echomsg 'Caskk: dictionary is still loading; press NextCandidate again when loading finishes'
      endif
      if result.commit_preedit && this._reconversion_pending isnot null_object
        const prepared = this._reconversion_pending
        this._reconversion_history.Add(result.text, prepared.query.reading, prepared.okuri,
          prepared.query.exact_okuri)
        this._reconversion_pending = null_object
        committed_conversion = true
      endif
    endfor
    if this._editor isnot null_object && this._editor.IsInCandidate()
      this._reconversion_pending = this._editor.GetCandidates()
    elseif !committed_conversion && !empty(results)
      this._reconversion_pending = null_object
    endif
    if committed_conversion
      if this._reconversion_record isnot null_object && this._enabled
        execute 'autocmd! caskk_reconversion * <buffer=' .. this._buffer .. '>'
      endif
      this._reconversion_record = null_object
      this._reconversion_start = []
    endif
    this._SyncCandidateMappings()
    if this._registration_auto && requested && this._editor isnot null_object
        && !this._editor.IsRegistrationSuspended() && this._editor.GetRegistrationRequest() isnot null_object
      this.OpenRegistrationWindow(configuration.GetRegistrationPrefill())
    endif
    this._SyncInputMode()
  enddef

  def _SaveChangedUserState(previous_revision: number)
    if this._preferences isnot user_runtime.Get() || configuration.GetStatePath() ==# ''
        || this._preferences.Revision() == previous_revision
      return
    endif
    const error = user_runtime.SaveAutomaticIfChanged(configuration.GetStatePath())
    if error !=# ''
      echohl ErrorMsg
      echomsg error
      echohl None
    endif
  enddef

  def _SyncCompletionEscape()
    const escape = mapping.Lhs('<Esc>')
    if this._enabled && !this._registration_input && this._inline_editor is null_object
        && this._editor.IsInCompletion() && this._editor.GetDisplayCandidatesInfo().selected_index >= 0
      if !this._candidate_mappings.Has(escape)
        this._candidate_mappings.Install(escape, this._InputMapping('DispatchInput', '<Esc>'))
      endif
    else
      this._candidate_mappings.RestoreKey(escape)
    endif
  enddef

  def _SyncInputMode()
    if this._editor is null_object
      return
    endif
    this._SyncCompletionEscape()
    const mode = this._editor.GetInputMode()
    const snapshot = this._editor.GetSnapshot()
    const marker = this._editor.IsInCandidate() || this._editor.IsInCompletion() ? 'candidate'
      : snapshot.in_preedit || this._editor.HasPendingModifier() ? 'modified' : ''
    this._input_mode = mode
    this._mode_marker = marker
    this._mode_view.Show(mode, marker)
  enddef

  def MoveModePopup()
    if this._editor isnot null_object && this._inline_editor is null_object
      this._mode_view.MoveToCursor()
    endif
  enddef

  def _AbandonExternallyChangedEditor(): bool
    if this._editor is null_object || this._editor.IsBufferCurrent()
      return false
    endif
    # Keep external edits intact; the old editor's tracked range and undo tick
    # can no longer safely be applied to the changed buffer.
    if this._inline_editor isnot null_object
      this._CloseInlineInput()
    endif
    this._candidate_mappings.Restore()
    this._editor.Abandon()
    this._editor = null_object
    this._mode_marker = ''
    this._mode_view.Close()
    return true
  enddef

  def _RefreshInlinePopup(message: string = '')
    if this._inline_editor is null_object
      return
    endif
    this._SyncCandidateMappings()
    this._inline_view.ShowEditor(this.GetRegistrationRequest(), this._inline_editor, message)
    const marker = this._inline_editor.Marker()
    const mode = this._inline_editor.input.GetInputMode()
    this._mode_view.Show(mode, marker, false, this._inline_view.ModeAnchor())
    this._input_mode = mode
    this._mode_marker = marker
  enddef

  def _AppendInlineResults(results: list<session.Result>)
    this._inline_editor.Append(results)
    this._RefreshInlinePopup()
  enddef

  def _CommitInlineComposition()
    this._inline_editor.Commit()
    this._RefreshInlinePopup()
  enddef

  def _CloseInlineInput()
    if this._inline_editor isnot null_object
      this._candidate_mappings.Restore()
    endif
    this._CloseAnnotation()
    this._delete_user_entry_pending = false
    this._inline_view.Close()
    this._mode_view.Close()
    this._mode_marker = ''
    this._inline_editor = null_object
    this._inline_mappings.Restore()
  enddef

  def _InstallInlineGuards()
    const paste_lhs = '<PasteStart>'
    this._inline_mappings.Install(paste_lhs, '<Cmd>call caskk#binding#PasteInline(' .. this._buffer .. ')<CR>')
    final seen: dict<bool> = {}
    for key in INLINE_GUARD_KEYS
      const lhs = mapping.Lhs(key)
      if has_key(seen, lhs) || index(values(this._keys), lhs) >= 0
        continue
      endif
      seen[lhs] = true
      this._inline_mappings.Install(lhs, '<Nop>')
    endfor
  enddef

  def _InstallInlineEscape()
    const lhs = mapping.Lhs('<Esc>')
    var argument = substitute(string('<Esc>'), '<', '<lt>', 'g')
    argument = substitute(argument, '\\', '<Bslash>', 'g')
    argument = substitute(argument, '|', '<Bar>', 'g')
    this._inline_mappings.Install(lhs, '<Cmd>call caskk#binding#DispatchInput('
      .. this._buffer .. ', ' .. argument .. ')<CR>')
  enddef

  def _RegistrationInitialReading(request: registration.Request, prefill: bool): string
    if !prefill
      return ''
    endif
    if this._affix_key !=# '' && request.okuri ==# ''
      return substitute(request.reading, '^>\|>$', '', 'g')
    endif
    return request.reading
  enddef

  def _OpenInlineRegistration(prefill: bool)
    if this._inline_editor isnot null_object
      throw 'caskk: inline registration is already open'
    endif
    this.SuspendRegistration()
    const request = this.GetRegistrationRequest()
    try
      this._mode_view.Close()
      this._inline_editor = registration_editor.Editor.new(session.Session.new(this._compiled, this._sticky, this._entries,
        this._preferences, this._RegistrationInitialReading(request, prefill), this._small_tsu_okuri_as_t,
        this._keyboard_layout, this._keyboard_layout_overrides, this._input_mode,
        this._register_mode_conversions, this._dictionary_index, '', this._keep_preedit_on_backspace, this._affix_key))
      this._InstallInlineEscape()
      const interrupt_lhs = mapping.Lhs('<C-C>')
      var interrupt_argument = substitute(string('<C-C>'), '<', '<lt>', 'g')
      interrupt_argument = substitute(interrupt_argument, '\\', '<Bslash>', 'g')
      interrupt_argument = substitute(interrupt_argument, '|', '<Bar>', 'g')
      this._inline_mappings.Install(interrupt_lhs, '<Cmd>call caskk#binding#DispatchInput(' .. this._buffer .. ', '
        .. interrupt_argument .. ')<CR>')
      this._InstallInlineGuards()
      this._RefreshInlinePopup()
    catch
      const reason = v:exception
      this._CloseInlineInput()
      this._editor.ResumeRegistration()
      throw 'caskk: cannot open inline registration: ' .. reason
    endtry
  enddef

  def _CancelInlineRegistration()
    this._CloseInlineInput()
    this._editor.ResumeRegistration()
    this._Record([this._editor.CancelRegistration(!this._disabled_during_inline_registration)])
    this._FinishDeferredDisable()
  enddef

  def _AcceptInlineRegistration()
    if this._inline_editor.input.InCandidate() || this._inline_editor.input.GetSnapshot().in_preedit
      this._AppendInlineResults(this._inline_editor.input.Commit())
    endif
    const candidate = registration_text.Parse(this._inline_editor.GetText())
    if candidate.text ==# ''
      this._RefreshInlinePopup('登録語を入力してください')
      return
    endif
    this._CloseInlineInput()
    this._editor.ResumeRegistration()
    this._Record([this._editor.Register(candidate)])
    this._FinishDeferredDisable()
  enddef

  def PasteInline()
    this._CheckTarget()
    this._CloseAnnotation()
    var text = ''
    while true
      const key = getcharstr()
      if key ==# "\<PasteEnd>"
        break
      endif
      text ..= key
    endwhile
    if text ==# '' || this._AbandonExternallyChangedEditor() || this._inline_editor is null_object
      return
    endif
    const previous_revision = this._preferences.Revision()
    try
      this._inline_editor.Paste(text)
      this._RefreshInlinePopup()
    finally
      this._SaveChangedUserState(previous_revision)
    endtry
  enddef

  def _FeedInline(key: string)
    this._AppendInlineResults(this._inline_editor.input.Feed(key ==# '<Space>' ? ' ' : key))
  enddef

  def _CanRunInlineCandidateAction(action: string): bool
    if action ==# 'DeleteUserEntry'
      return this._inline_editor.input.CanDeleteUserEntry()
    endif
    return index(['NextCandidate', 'PreviousCandidate', 'Commit',
      'TogglePin', 'ToggleDemote', 'AbbreviationMode'], action) >= 0
  enddef

  def _InputMapping(handler: string, key: string): string
    var argument = substitute(string(key), '<', '<lt>', 'g')
    argument = substitute(argument, '\\', '<Bslash>', 'g')
    argument = substitute(argument, '|', '<Bar>', 'g')
    return '<Cmd>call caskk#binding#' .. handler .. '(' .. this._buffer .. ', ' .. argument .. ')<CR>'
  enddef

  def _CandidateSession(): session.Session
    if this._inline_editor isnot null_object
      return this._inline_editor.input
    endif
    return this._editor is null_object ? null_object : this._editor.CandidateSession()
  enddef

  def _SyncCandidateMappings()
    if bufnr('%') != this._buffer
      return
    endif
    const current = this._CandidateSession()
    if current is null_object || !current.InCandidate()
      this._candidate_mappings.Restore()
      return
    endif
    const inline = this._inline_editor isnot null_object
    const keys = candidate_view.PageKeys(inline)
    const regular = this._enabled || inline
    for key in configuration.GetCandidateSelectKeys()
      const lhs = mapping.Lhs(key)
      if index(keys, key) < 0
        this._candidate_mappings.RestoreKey(lhs)
      elseif !this._candidate_mappings.Has(lhs) && (!regular || index(values(this._keys), lhs) < 0)
        this._candidate_mappings.Install(lhs, this._InputMapping(regular ? 'DispatchInput' : 'ReconversionInput', key))
      endif
    endfor
  enddef

  def ResizeCandidateList()
    const current = this._CandidateSession()
    if current isnot null_object && current.InCandidate()
        && !this._delete_user_entry_pending && !this._annotation.active
      this._RefreshCandidateList()
    endif
  enddef

  def _RefreshCandidateList()
    if this._inline_editor isnot null_object
      this._RefreshInlinePopup()
    else
      this._SyncCandidateMappings()
      this._editor.RefreshCandidatePopup()
    endif
  enddef

  def _HandleCandidateKey(key: string): bool
    const current = this._CandidateSession()
    if current is null_object || !current.InCandidate()
      return false
    endif
    const inline = this._inline_editor isnot null_object
    const keys = candidate_view.PageKeys(inline)
    if empty(keys)
      return false
    endif
    const label = index(mapnew(keys, (_, token) => mapping.Lhs(token)), mapping.Lhs(key))
    if label < 0
      return false
    endif
    const target = conversion.PageStart(current.CandidateIndex(), len(keys)) + label
    if target < len(current.GetCandidates().candidates)
      if inline
        this._AppendInlineResults([current.SelectCandidate(target)])
      else
        this._Record([this._editor.SelectCandidate(target)])
      endif
    endif
    return true
  enddef

  def _DispatchInline(key: string)
    this._inline_editor.input.InterruptAffixSequence(key)
    if this._HandleCandidateKey(key)
      return
    endif
    if key ==# '<Esc>'
      if this._inline_editor.input.InCandidate()
        this._AppendInlineResults(this._inline_editor.input.Commit())
      else
        this._CancelInlineRegistration()
      endif
      return
    elseif key ==# '<CR>'
      this._AcceptInlineRegistration()
      return
    elseif key ==# '<C-C>'
      this._CloseInlineInput()
      this.Leave(true)
      this._FinishDeferredDisable()
      if !this._persist_input_mode
        this._input_mode = input_mode.HIRAGANA
      endif
      feedkeys(keycode.Encode(key), 'in')
      return
    elseif (key ==# '<BS>' || key ==# '<C-H>')
        && (!this._inline_editor.input.InCandidate() || has_key(this._native, key)
          || (has_key(this._actions, key) && !this._CanRunInlineCandidateAction(this._actions[key])))
      if this._inline_editor.input.BackspacePending()
        this._RefreshInlinePopup()
      else
        const result = this._inline_editor.input.BackspacePreedit()
        if result isnot null_object
          this._RefreshInlinePopup()
        else
          this._CommitInlineComposition()
          this._inline_editor.Delete(true)
          this._RefreshInlinePopup()
        endif
      endif
      return
    elseif key ==# '<Left>' || key ==# '<Right>'
      this._inline_editor.Move(key ==# '<Left>' ? -1 : 1)
      this._RefreshInlinePopup()
      return
    elseif key ==# '<Del>'
      this._CommitInlineComposition()
      this._inline_editor.Delete(false)
      this._RefreshInlinePopup()
      return
    elseif has_key(this._native, key) && !this._inline_editor.input.HandlesAffixInput(key)
      # Native editing and motion outside the supported registration editor
      # are consumed so they cannot alter the suspended source buffer.
      return
    endif

    if this._disabled_during_inline_registration
      const literal = key ==# '<Space>' ? ' '
        : strchars(key) == 1 && char2nr(key) >= 0x20 && char2nr(key) != 0x7f ? key : ''
      if literal !=# ''
        this._inline_editor.InsertLiteral(literal)
        this._RefreshInlinePopup()
      endif
      return
    endif

    const action = get(this._actions, key, '')
    if action !=# '' && this._inline_editor.input.IsSpecialContinuation(key)
      this._AppendInlineResults(this._inline_editor.input.Feed(key))
      return
    endif
    if index(['NextCompletion', 'PreviousCompletion', 'CancelCompletion'], action) >= 0
      return
    elseif action ==# 'NextCandidate'
      if this._inline_editor.input.InCandidate()
        this._AppendInlineResults([this._inline_editor.input.MoveCandidatePage(len(candidate_view.PageKeys(true)), 1)])
      else
        const results = this._inline_editor.input.StartConversion(this._entries, this._preferences)
        if empty(results)
          this._FeedInline(key)
        else
          this._AppendInlineResults(results)
        endif
      endif
    elseif action ==# 'PreviousCandidate' && this._inline_editor.input.InCandidate()
      this._AppendInlineResults([this._inline_editor.input.MoveCandidatePage(len(candidate_view.PageKeys(true)), -1)])
    elseif action ==# 'TogglePin' && this._inline_editor.input.InCandidate()
      this._inline_editor.input.TogglePin()
      this._RefreshInlinePopup()
    elseif action ==# 'ToggleDemote' && this._inline_editor.input.InCandidate()
      this._inline_editor.input.ToggleDemote()
      this._RefreshInlinePopup()
    elseif action ==# 'DeleteUserEntry' && this._inline_editor.input.CanDeleteUserEntry()
      this._RequestDeleteUserEntryConfirmation()
    elseif action ==# 'Commit'
      this._AppendInlineResults(this._inline_editor.input.Commit())
    elseif action ==# 'OpenRegistration'
      return
    elseif mapping.ModeForAction(action) ==# input_mode.ABBREVIATION
        && this._inline_editor.input.InCandidate()
      this._AppendInlineResults(this._inline_editor.input.Commit())
      this._inline_editor.input.SetInputMode(input_mode.ABBREVIATION)
      this._RefreshInlinePopup()
    elseif mapping.ModeForAction(action) !=# '' && this._inline_editor.input.CanChangeInputMode()
      this._inline_editor.input.SetInputMode(mapping.ModeForAction(action))
      this._RefreshInlinePopup()
    elseif mapping.ModeForAction(action) !=# ''
        && this._inline_editor.input.CanCommitPreeditAsMode(mapping.ModeForAction(action))
      this._AppendInlineResults(this._inline_editor.input.CommitPreeditAsMode(mapping.ModeForAction(action)))
    else
      this._FeedInline(key)
    endif
  enddef

  def _RequestDeleteUserEntryConfirmation()
    this._delete_user_entry_pending = true
    const message = 'ユーザー辞書から削除しますか？ y:削除 n/Esc:取消'
    if this._inline_editor isnot null_object
      this._RefreshInlinePopup(message)
    elseif this._editor isnot null_object
      this._InstallDeleteEscape()
      this._editor.ShowDeleteUserEntryConfirmation(message)
    endif
  enddef

  def _InstallDeleteEscape()
    const lhs = mapping.Lhs('<Esc>')
    if this._delete_mappings.Has(lhs) || this._candidate_mappings.Has(lhs)
      return
    endif
    if !this._enabled
      for key in ['y', 'Y', 'n', 'N', '<Esc>']
        this._delete_mappings.Install(mapping.Lhs(key), this._InputMapping('ReconversionInput', key))
      endfor
    else
      this._delete_mappings.Install(lhs, this._InputMapping('DispatchInput', '<Esc>'))
    endif
  enddef

  def _RestoreDeleteEscape()
    this._delete_mappings.Restore()
  enddef

  def _ResolveDeleteUserEntryConfirmation(key: string): bool
    if !this._delete_user_entry_pending
      return false
    endif
    this._delete_user_entry_pending = false
    this._RestoreDeleteEscape()
    if key ==# 'y' || key ==# 'Y'
      if this._inline_editor isnot null_object && this._inline_editor.input.CanDeleteUserEntry()
        this._AppendInlineResults([this._inline_editor.input.DeleteUserEntry()])
      elseif this._editor isnot null_object && this._editor.CanDeleteUserEntry()
        this._Record([this._editor.DeleteUserEntry()])
      endif
      return true
    endif
    if this._inline_editor isnot null_object
      this._RefreshInlinePopup()
    elseif this._editor isnot null_object
      this._editor.RefreshCandidatePopup()
    endif
    return key ==# 'n' || key ==# 'N' || key ==# '<Esc>'
  enddef

  def _CanRunAction(action: string): bool
    if this._editor is null_object
      return false
    endif
    const snapshot = this._editor.GetSnapshot()
    const has_candidate = this._editor.IsInCandidate()
    if action ==# 'NextCompletion'
      return this._editor.IsInCompletion() || (!has_candidate && snapshot.in_preedit)
    elseif action ==# 'PreviousCompletion' || action ==# 'CancelCompletion'
      return this._editor.IsInCompletion()
    elseif action ==# 'NextCandidate'
      return has_candidate || snapshot.in_preedit || this._editor.HasPendingNasal(true)
    elseif action ==# 'PreviousCandidate'
      return has_candidate
    elseif action ==# 'TogglePin' || action ==# 'ToggleDemote'
      return has_candidate
    elseif action ==# 'DeleteUserEntry'
      return this._editor.CanDeleteUserEntry()
    elseif action ==# 'Commit'
      return has_candidate || snapshot.in_preedit || this._editor.HasPendingNasal(false)
    elseif action ==# 'OpenRegistration'
      return this.GetRegistrationRequest() isnot null_object
    elseif mapping.ModeForAction(action) != ''
      return (mapping.ModeForAction(action) ==# input_mode.ABBREVIATION && has_candidate)
        || this._editor.CanChangeInputMode()
        || this._editor.CanCommitPreeditAsMode(mapping.ModeForAction(action))
    endif
    return false
  enddef

  def _StopCompletionSearch()
    if this._completion_timer >= 0
      timer_stop(this._completion_timer)
    endif
    if this._completion_editor isnot null_object
      this._completion_editor.CancelCompletionSearch()
    endif
    this._completion_timer = -1
    this._completion_search = null_object
    this._completion_editor = null_object
  enddef

  def _StartCompletionSearch(select: bool = false)
    this._StopCompletionSearch()
    const search = this._editor.CreateCompletionSearch(configuration.GetInput().completion_min_length)
    if search is null_object
      return
    endif
    this._completion_select = select
    this._completion_search = search
    this._completion_editor = this._editor
    this._completion_timer = timer_start(1, this._AdvanceCompletion, {repeat: -1})
  enddef

  def _AdvanceCompletion(timer: number)
    this.Observe(() => this._ApplyCompletionTimer(timer))
  enddef

  def _ApplyCompletionTimer(timer: number)
    if timer != this._completion_timer
      return
    endif
    if this._editor isnot this._completion_editor || !this._enabled
        || !this._editor.CanApplyCompletion() || !this._completion_search.IsCurrent()
      this._StopCompletionSearch()
      return
    endif
    try
      if this._completion_search.Step(64)
        const shown = this._editor.ApplyCompletion(this._completion_search, this._completion_select)
        this._StopCompletionSearch()
        if shown
          this._SyncInputMode()
        endif
      endif
    catch
      this._StopCompletionSearch()
      throw v:exception
    endtry
  enddef

  def _ShowAutomaticCompletion()
    if !configuration.GetCandidatePopup() || this._editor is null_object
        || this._editor.IsRegistrationSuspended() || this._editor.IsInCompletion()
      return
    endif
    if this._affix_key !=# '' && this._editor.GetSnapshot().reading =~# '^>\|>$'
      this._StopCompletionSearch()
      return
    endif
    this._StartCompletionSearch()
  enddef

  def _FeedEditor(key: string)
    this._Record(this._editor.Feed(key))
    this._ShowAutomaticCompletion()
  enddef

  def _FallbackActionKey(key: string)
    const literal = key ==# '<Space>' ? ' '
      : strchars(key) == 1 && char2nr(key) >= 0x20 && char2nr(key) != 0x7f ? key : ''
    if literal !=# ''
      if this._editor is null_object
        this.Enter()
      endif
      this._FeedEditor(literal)
      return
    endif
    this.Leave()
    this._mappings.Release(this._keys[key])
    feedkeys(keycode.Encode(key) .. "\<Cmd>call caskk#binding#ReinstallActionMapping("
      .. this._buffer .. ', ' .. string(key) .. ")\<CR>\<Cmd>call caskk#binding#ResumeAfterNativeInput("
      .. this._buffer .. ")\<CR>", 'im')
  enddef

  def ReinstallActionMapping(key: string)
    if !this._enabled
      return
    endif
    var argument = substitute(string(key), '<', '<lt>', 'g')
    argument = substitute(argument, '\\', '<Bslash>', 'g')
    argument = substitute(argument, '|', '<Bar>', 'g')
    this._mappings.Reinstall(this._keys[key], '<Cmd>call caskk#binding#DispatchInput(' .. this._buffer .. ', ' .. argument .. ')<CR>')
  enddef

  def Enter()
    this._CheckTarget()
    if this._editor isnot null_object && this._editor.IsRegistrationSuspended()
      throw 'caskk: input is suspended for dictionary registration'
    endif
    const reconverting = this._reconversion_record isnot null_object && !empty(this._reconversion_start)
    if reconverting
      cursor(this._reconversion_start[0], this._reconversion_start[1])
    endif
    this._editor = insert.Editor.new(this._compiled, this._sticky, this._entries, this._preferences,
      this._initial_reading, this._small_tsu_okuri_as_t, this._keyboard_layout,
      this._keyboard_layout_overrides, this._input_mode, this._register_mode_conversions,
      this._dictionary_index,
      reconverting ? this._reconversion_record.okuri : '',
      reconverting ? this._reconversion_record.text : '',
      configuration.GetUndoRevertToReading(), this._keep_preedit_on_backspace, this._affix_key)
    this._initial_reading = ''
    this._mode_marker = ''
    this._mode_view.Show(this._input_mode, this._mode_marker)
    if reconverting
      this._reconversion_start = []
      this._reconversion_pending = this._editor.GetCandidates()
      this._SyncCandidateMappings()
    endif
  enddef

  def EnterOnInsertEnter()
    if this._reconversion_record isnot null_object && !empty(this._reconversion_start)
        && this._editor is null_object
      this.Enter()
      return
    endif
    const id = string(this._buffer)
    if (has_key(reconversion_owners, id) && reconversion_owners[id].HasActiveReconversion())
        || this.HasActiveReconversion()
      return
    endif
    if this._enabled && this._editor is null_object && mode(1) =~# '^i'
        && bufnr('%') == this._buffer
      this.Enter()
    endif
  enddef

  def IsReplayingNativeAffixKey(): bool
    return this._replaying_native_affix_key
  enddef

  def ResumeAfterNativeInput()
    this._replaying_native_affix_key = false
    if this._enabled && mode(1) =~# '^i' && bufnr('%') == this._buffer
      this.Enter()
    endif
  enddef

  def Leave(force: bool = false, leaving_window: bool = false)
    this._StopCompletionSearch()
    const previous_revision = this._preferences.Revision()
    const temporary_inline = this._disable_after_registration && this._inline_editor isnot null_object
    try
      this._LeaveInternal(force, leaving_window)
    finally
      if temporary_inline && this._inline_editor is null_object
        this._FinishDeferredDisable()
      endif
      this._SaveChangedUserState(previous_revision)
    endtry
  enddef

  def _LeaveInternal(force: bool, leaving_window: bool)
    this._CloseAnnotation()
    this._delete_user_entry_pending = false
    this._RestoreDeleteEscape()
    this._candidate_mappings.Restore()
    if this._editor is null_object
      return
    endif
    if !force && this._editor.IsRegistrationSuspended() && this._inline_editor is null_object
      return
    endif
    if this._AbandonExternallyChangedEditor()
      return
    endif
    try
      const active_mode = this._editor.GetInputMode()
      # Window closure can fire leave events before the registration owner's
      # cancellation callback. Only explicit draft commits should learn here.
      if !leaving_window || !this._registration_input || !this._editor.IsInCandidate()
        this._Record(this._editor.Close())
      endif
      this._input_mode = !this._persist_input_mode && mode(1) !~# '^i'
        ? input_mode.HIRAGANA : active_mode
    finally
      this._editor.Abandon()
      this._editor = null_object
      this._reconversion_record = null_object
      this._reconversion_start = []
      this._mode_view.Close()
      this._CloseInlineInput()
    endtry
  enddef

  def Dispatch(key: string)
    const cancel_pending = this._completion_search isnot null_object
      && get(this._actions, key, '') ==# 'CancelCompletion'
    this._StopCompletionSearch()
    if cancel_pending
      return
    endif
    const previous_revision = this._preferences.Revision()
    try
      this._DispatchInput(key)
    finally
      if this._enabled && this._reconversion_record isnot null_object && !this.HasActiveReconversion()
          && this.GetRegistrationRequest() is null_object
        this._CloseReconversion()
      endif
      this._SaveChangedUserState(previous_revision)
    endtry
  enddef

  def _CloseAnnotation()
    this._annotation.SetActive(false)
    if this._annotation_window != 0
      popup_close(this._annotation_window)
      this._annotation_window = 0
    endif
  enddef

  def _RenderAnnotation()
    const lines = this._annotation.Lines()
    if this._inline_editor isnot null_object
      this._inline_view.ShowEditor(this.GetRegistrationRequest(), this._inline_editor, '', lines, this._annotation.SelectedLine())
    elseif empty(lines)
      if this._annotation_window != 0
        popup_close(this._annotation_window)
        this._annotation_window = 0
      endif
    elseif this._annotation_window == 0
      this._annotation_window = popup_create(lines, {line: 'cursor+1', col: 'cursor',
        pos: 'topleft', posinvert: true, padding: [0, 1, 0, 1], highlight: 'Pmenu'})
    else
      popup_settext(this._annotation_window, lines)
    endif
    if this._annotation_window != 0
      candidate_view.HighlightSelection(this._annotation_window, this._annotation.SelectedLine())
    endif
  enddef

  def _ReplaceAnnotation(text: string)
    if this._inline_editor isnot null_object
      this._inline_editor.ReplaceBeforeCursor(strchars(this._annotation.prefix), text)
    else
      if getline(this._annotation_line) !=# this._annotation_before .. this._annotation.prefix .. this._annotation_after
        this._CloseAnnotation()
        throw 'caskk: registration text changed during annotation completion'
      endif
      setline(this._annotation_line, this._annotation_before .. text .. this._annotation_after)
      cursor(this._annotation_line, this._annotation_column + strlen(text))
    endif
    this._annotation.Update(text, this._annotation_request.okuri, this._annotation_request.reading)
  enddef

  def HandleAnnotation(key: string): bool
    if !this._annotation.active
      if !configuration.GetCandidatePopup()
          || (!this._registration_input && this._inline_editor is null_object)
        return false
      endif
      const shortcut = key ==# '<Tab>'
      if key !=# '@' && !shortcut
        return false
      endif
      const inline = this._inline_editor isnot null_object
      const input = this._CandidateSession()
      if shortcut && input isnot null_object && input.InCandidate()
        return false
      endif
      const prefix = inline ? this._inline_editor.Prefix() .. this._inline_editor.Insertion()
        : strpart(getline('.'), 0, col('.') - 1)
      const separator = stridx(prefix, ';')
      const token = shortcut && separator >= 0
        ? matchstr(strpart(prefix, separator), '[;[:space:]]\zs@[0-9A-Za-z-]*$') : ''
      const append_separator = shortcut && separator < 0 && trim(prefix) !=# ''
        && (inline ? this._inline_editor.Suffix() ==# '' : col('.') > strlen(getline('.')))
      if !append_separator && token ==# '' && (separator < 0 || prefix !~# '[;[:space:]]$')
        return false
      endif
      this._annotation_request = inline ? this.GetRegistrationRequest() : this._parent_registration_request
      if inline
        this._inline_editor.Commit()
        if append_separator
          this._inline_editor.InsertLiteral(';')
        endif
      else
        this.Leave()
        const column = col('.') - strlen(token)
        this._annotation_before = strpart(getline('.'), 0, column - 1)
        this._annotation_after = strpart(getline('.'), col('.') - 1)
        this._annotation_line = line('.')
        if append_separator
          this._annotation_before ..= ';'
          setline(this._annotation_line, this._annotation_before .. this._annotation_after)
        endif
        this._annotation_column = strlen(this._annotation_before) + 1
      endif
      this._annotation.Update(token, this._annotation_request.okuri, this._annotation_request.reading)
      this._annotation.SetActive(true)
      this._ReplaceAnnotation(token ==# '' ? '@' : token)
      this._RenderAnnotation()
      return true
    endif
    if key ==# '<Down>' || key ==# '<Tab>'
      this._annotation.Move(1)
    elseif key ==# '<Up>' || key ==# '<S-Tab>'
      this._annotation.Move(-1)
    elseif key ==# '<CR>' || key ==# '<Esc>'
      if key ==# '<CR>' && !empty(this._annotation.items)
        this._ReplaceAnnotation(this._annotation.items[this._annotation.selected].word)
      endif
      this._CloseAnnotation()
      if this._inline_editor isnot null_object
        this._RefreshInlinePopup()
      elseif this._enabled && mode(1) =~# '^i'
        this.Enter()
      endif
      return true
    elseif key ==# '<BS>' || key ==# '<C-H>'
      this._ReplaceAnnotation(strcharpart(this._annotation.prefix, 0, strchars(this._annotation.prefix) - 1))
      if this._annotation.prefix == ''
        this.HandleAnnotation('<Esc>')
        return true
      endif
    elseif key =~# '^[0-9A-Za-z-]$'
      this._ReplaceAnnotation(this._annotation.prefix .. key)
    else
      this.HandleAnnotation('<Esc>')
      return false
    endif
    this._RenderAnnotation()
    return true
  enddef

  def _Backspace(): bool
    if this._editor is null_object
      return false
    endif
    if this._enabled && !this._registration_input && this._reconversion_record is null_object
        && this._editor.IsInCandidate()
      this._Record([this._editor.CancelConversion()])
      return true
    endif
    if !this._editor.Backspace()
      return false
    endif
    this._SyncCandidateMappings()
    this._reconversion_pending = null_object
    this._ShowAutomaticCompletion()
    this._SyncInputMode()
    return true
  enddef

  def _DispatchInput(key: string)
    this._CheckTarget()
    if this.HandleAnnotation(key)
      return
    endif
    const completion_escape = key ==# '<Esc>' && this._candidate_mappings.Has(mapping.Lhs(key))
    this._AbandonExternallyChangedEditor()
    if this._ResolveDeleteUserEntryConfirmation(key)
      return
    endif
    if this._inline_editor isnot null_object
      this._DispatchInline(key)
      return
    endif
    if completion_escape
      if this._editor isnot null_object && this._editor.IsInCompletion()
        this._Record(this._editor.Commit())
      endif
      feedkeys("\<Esc>", 'in')
      return
    endif
    if this._editor isnot null_object
      this._editor.CandidateSession().InterruptAffixSequence(key)
    endif
    if this._HandleCandidateKey(key)
      return
    endif
    if this._editor isnot null_object && this._editor.IsRegistrationSuspended()
      throw 'caskk: input is suspended for dictionary registration'
    endif
    if key ==# '<CR>' && this._editor isnot null_object
        && this._editor.GetInputMode() ==# input_mode.ABBREVIATION
        && this._editor.GetSnapshot().in_preedit && !this._editor.IsInCandidate()
        && (!this._editor.IsInCompletion() || this._editor.GetDisplayCandidatesInfo().selected_index < 0)
      this._editor.CancelCompletion()
      this._Record(this._editor.Commit())
      return
    endif
    if key ==# '<CR>' && this._editor isnot null_object && this._editor.IsInCompletion()
        && this._editor.GetDisplayCandidatesInfo().selected_index < 0
      this._editor.CancelCompletion()
    endif
    if this._editor isnot null_object && this._editor.IsInCompletion()
      const completion_action = get(this._actions, key, '')
      const conversion_space = (key ==# '<Space>' || key ==# ' ') && completion_action ==# 'NextCandidate'
      if key ==# '<CR>' || completion_action ==# 'Commit'
        this._Record(this._editor.Commit())
        return
      elseif completion_action ==# 'NextCompletion'
          || (completion_action == '' && key ==# '<Down>')
        this._editor.MoveCompletion(1)
        this._SyncInputMode()
        return
      elseif completion_action ==# 'PreviousCompletion'
          || (completion_action == '' && key ==# '<Up>')
        this._editor.MoveCompletion(-1)
        this._SyncInputMode()
        return
      elseif completion_action ==# 'CancelCompletion'
        this._editor.CancelCompletion()
        this._SyncInputMode()
        return
      elseif (key ==# '<BS>' || key ==# '<C-H>')
        this._editor.CancelCompletion()
        this._editor.Backspace()
        this._reconversion_pending = null_object
        this._ShowAutomaticCompletion()
        this._SyncInputMode()
        return
      elseif this._editor.GetDisplayCandidatesInfo().selected_index >= 0
          && (conversion_space || (strchars(key) == 1 && !has_key(this._native, key)
            && (completion_action == '' || !this._CanRunAction(completion_action))))
        this._Record(this._editor.Commit())
        if conversion_space
          this._FeedEditor(' ')
          return
        endif
      else
        this._editor.CancelCompletion()
      endif
    endif
    if this._editor isnot null_object && this._editor.MoveWithinPreedit(key)
      this._SyncInputMode()
      return
    endif
    if this._editor isnot null_object
      this._editor.RestorePreeditCursor()
    endif
    if has_key(this._native, key) && (this._editor is null_object
        || !this._editor.CandidateSession().HandlesAffixInput(key))
      if (key ==# '<BS>' || key ==# '<C-H>') && this._Backspace()
        return
      endif
      # End the IME transaction before native motion or editing. Replay ahead
      # of later input without remapping back into this binding.
      this.Leave()
      this._replaying_native_affix_key = key ==# this._affix_key
      feedkeys(keycode.Encode(key) .. "\<Cmd>call caskk#binding#ResumeAfterNativeInput("
        .. this._buffer .. ")\<CR>", 'in')
      return
    endif
    if this._editor is null_object
      this.Enter()
    endif
    const action = get(this._actions, key, '')
    if action !=# '' && this._editor.IsSpecialContinuation(key)
      this._FeedEditor(key)
      return
    endif
    if (key ==# '<BS>' || key ==# '<C-H>') && action !=# '' && !this._CanRunAction(action)
        && this._Backspace()
      return
    endif
    if action !=# '' && !this._CanRunAction(action)
      this._FallbackActionKey(key)
    elseif action ==# 'NextCompletion'
      this._StartCompletionSearch(true)
      this._SyncInputMode()
    elseif action ==# 'NextCandidate'
      if this._editor.IsInCandidate()
        this._Record([this._editor.MoveCandidatePage(len(candidate_view.PageKeys()), 1)])
      else
        this._Record(this._editor.StartConversion())
      endif
    elseif action ==# 'PreviousCandidate'
      this._Record([this._editor.MoveCandidatePage(len(candidate_view.PageKeys()), -1)])
    elseif action ==# 'TogglePin'
      this._editor.TogglePin()
    elseif action ==# 'ToggleDemote'
      this._editor.ToggleDemote()
    elseif action ==# 'DeleteUserEntry'
      this._RequestDeleteUserEntryConfirmation()
    elseif action ==# 'Commit'
      this._Record(this._editor.Commit())
    elseif action ==# 'OpenRegistration'
      this.OpenRegistrationWindow(configuration.GetRegistrationPrefill())
    elseif mapping.ModeForAction(action) ==# input_mode.ABBREVIATION && this._editor.IsInCandidate()
      this._Record(this._editor.Commit())
      this._editor.SetInputMode(input_mode.ABBREVIATION)
      this._input_mode = this._editor.GetInputMode()
      this._mode_marker = ''
      this._mode_view.Show(this._input_mode, this._mode_marker)
    elseif mapping.ModeForAction(action) != ''
      const mode = mapping.ModeForAction(action)
      if this._editor.CanCommitPreeditAsMode(mode)
        this._Record(this._editor.CommitPreeditAsMode(mode))
      else
        this._editor.SetInputMode(mode)
        this._input_mode = this._editor.GetInputMode()
        this._mode_marker = ''
        this._mode_view.Show(this._input_mode, this._mode_marker)
      endif
    else
      this._FeedEditor(key)
    endif
  enddef

  def RestoreReconversionMappings()
    this._candidate_mappings.Restore()
    this._reconversion_mappings.Restore()
  enddef

  def _CloseReconversion()
    this._delete_user_entry_pending = false
    this._RestoreDeleteEscape()
    this.RestoreReconversionMappings()
    execute 'autocmd! caskk_reconversion * <buffer=' .. this._buffer .. '>'
    this._reconversion_record = null_object
    this._reconversion_start = []
    if !this._enabled && this._editor isnot null_object
      this._editor.Abandon()
      this._editor = null_object
    endif
    const id = string(this._buffer)
    if has_key(bindings, id) && bindings[id].IsEnabled() && mode(1) =~# '^i'
      bindings[id].ResumeAfterReconversion()
    endif
  enddef

  def Reconvert(): bool
    this._CheckTarget()
    if !&l:modifiable || mode(1) !~# '^n'
        || this.HasActiveReconversion()
      return false
    endif
    const match = this._reconversion_history.Find(getline('.'), col('.') - 1)
    if match is null_object
      return false
    endif
    const record = match.record
    const prepared = conversion.Prepare(this._entries, this._preferences, record.reading, record.okuri,
      this._small_tsu_okuri_as_t, this._dictionary_index)
    if empty(prepared.candidates)
      return false
    endif
    this._reconversion_record = record
    this._reconversion_start = [line('.'), match.start_byte + 1]
    this._initial_reading = record.reading
    if !this._enabled
      this._InstallReconversionActionMappings()
      execute 'autocmd caskk_reconversion InsertEnter <buffer=' .. this._buffer
        .. '> call caskk#binding#EnterReconversion(' .. this._buffer .. ')'
      execute 'autocmd caskk_reconversion InsertLeave,BufLeave,WinLeave <buffer='
        .. this._buffer .. '> call caskk#binding#CancelReconversion(' .. this._buffer .. ')'
      execute 'autocmd caskk_reconversion InsertCharPre <buffer=' .. this._buffer
        .. '> BeforeReconversionCharacter(' .. this._buffer .. ')'
      execute 'autocmd caskk_reconversion BufWipeout <buffer=' .. this._buffer
        .. '> call caskk#binding#ForgetReconversion(' .. this._buffer .. ')'
    endif
    startinsert!
    return true
  enddef

  def ReconversionInput(key: string)
    if this._enabled
      this.Dispatch(key)
      return
    endif
    if !this.HasActiveReconversion()
      return
    endif
    const previous_revision = this._preferences.Revision()
    try
      this._DispatchReconversion(key)
    finally
      this._SaveChangedUserState(previous_revision)
    endtry
  enddef

  def _DispatchReconversion(key: string)
    if !this._ResolveDeleteUserEntryConfirmation(key) && !this._HandleCandidateKey(key)
      const action = get(this._actions, key, '')
      const size = len(candidate_view.PageKeys())
      if action ==# 'NextCandidate' || action ==# 'PreviousCandidate'
        this._Record([this._editor.MoveCandidatePage(size, action ==# 'NextCandidate' ? 1 : -1)])
      elseif action ==# 'Commit'
        this._Record(this._editor.Commit())
      elseif action ==# 'TogglePin'
        this._editor.TogglePin()
      elseif action ==# 'ToggleDemote'
        this._editor.ToggleDemote()
      elseif action ==# 'DeleteUserEntry' && this._editor.CanDeleteUserEntry()
        this._RequestDeleteUserEntryConfirmation()
      endif
    endif
    if this._editor is null_object || this._editor.IsRegistrationSuspended()
      return
    elseif this.GetRegistrationRequest() isnot null_object
      this.RestoreReconversionMappings()
    elseif !this.HasActiveReconversion()
      this._CloseReconversion()
    endif
  enddef

  def BeforeReconversionCharacter()
    if this._enabled || this._reconversion_record is null_object || empty(candidate_view.PageKeys())
      return
    endif
    # InsertCharPre is text-locked. Close the selection before replaying the
    # character natively, after its original mappings have already run.
    const text = v:char
    v:char = ''
    feedkeys("\<Cmd>call caskk#binding#CancelReconversion(" .. this._buffer .. ")\<CR>" .. text, 'in')
  enddef

  def CancelReconversion()
    if this._reconversion_record isnot null_object
      this._CloseReconversion()
    endif
  enddef

  def RestoreInputMode(previous: Binding)
    if this._persist_input_mode && previous._persist_input_mode
      this._input_mode = previous._input_mode
    endif
  enddef

  def GetReconversionHistory(): reconversion.History
    return this._reconversion_history
  enddef

  def HasActiveReconversion(): bool
    return this._reconversion_record isnot null_object && this._editor isnot null_object
      && this._editor.IsInCandidate()
  enddef

  def PrepareForBindingDisable(active: Binding)
    if !this.HasActiveReconversion()
      return
    endif
    this._reconversion_mappings.InheritSaved(active._mappings)
  enddef

  def ResumeAfterReconversion()
    if this._enabled && this._editor is null_object && mode(1) =~# '^i'
        && bufnr('%') == this._buffer
      this.Enter()
    endif
  enddef

  def ForgetReconversion()
    this._reconversion_record = null_object
  enddef

  def Forget()
    this._CloseAnnotation()
    this._StopCompletionSearch()
    this._CloseReconversion()
    const id = string(this._buffer)
    if has_key(reconversion_owners, id)
      if reconversion_owners[id] isnot this
        reconversion_owners[id].ForgetReconversion()
      endif
      remove(reconversion_owners, id)
    endif
    if this._registration_window isnot null_object
      this.SubmitRegistrationWindow(this._registration_window.buffer, true)
    endif
    if this._enabled
      remove(bindings, string(this._buffer))
    endif
    if this._editor isnot null_object
      this._editor.Abandon()
    endif
    this._editor = null_object
    this._ClearRegistrationReply()
    this._mappings.Forget()
    this._enabled = false
    this._mode_view.Close()
    this._CloseInlineInput()
  enddef

  def GetStatus(): dict<any>
    const current = this._CandidateSession()
    if current is null_object
      return {enabled: true, input_mode: this._input_mode, state: 'Direct'}
    endif
    return current.GetStatus()
  enddef

  def IsEnabled(): bool
    return this._enabled && !this._disable_after_registration
  enddef

  def GetEditor(): insert.Editor
    return this._editor
  enddef

  def GetRegistrationRequest(): registration.Request
    if this._editor is null_object
      return null_object
    endif
    const request = this._editor.GetRegistrationRequest()
    if request is null_object
      return null_object
    endif
    return registration.Request.new(request.query.reading, request.okuri,
      request.query.exact_okuri, request.query.lookup_key)
  enddef

  def OpenRegistrationWindow(prefill: bool = true)
    this._CheckTarget()
    if !this._enabled && !this._disabled_during_inline_registration
      # A disabled reconversion can exhaust its pages. Let the registration
      # editor use the regular mappings until that request is resolved.
      this.RestoreReconversionMappings()
      execute 'autocmd! caskk_reconversion * <buffer=' .. this._buffer .. '>'
      this.Enable()
      this._disable_after_registration = true
      try
        this._OpenRegistrationField(prefill)
      catch
        const reason = v:exception
        this._disable_after_registration = false
        this.Disable(true)
        throw reason
      endtry
      return
    endif
    this._OpenRegistrationField(prefill)
  enddef

  def _OpenRegistrationField(prefill: bool)
    if configuration.GetRegistrationInline()
      this._OpenInlineRegistration(prefill)
      return
    endif
    if this._registration_window isnot null_object
      throw 'caskk: dictionary registration window is already open'
    endif
    this.SuspendRegistration()
    const request = this.GetRegistrationRequest()
    try
      const window = registration_window.Open(request)
      this._registration_window = window
      registration_owners[string(this._buffer)] = this
      const child = Binding.new(this._compiled, this._sticky, this._entries,
        this._preferences, this._actions, this._RegistrationInitialReading(request, prefill), this._registration_auto,
        this._small_tsu_okuri_as_t, this._keyboard_layout, this._keyboard_layout_overrides,
        false, this._register_mode_conversions, this._dictionary_index, null_object, this._keep_preedit_on_backspace, this._affix_key)
      child._registration_input = true
      child._parent_registration_request = request
      child.Enable()
      const arguments = this._buffer .. ', ' .. window.buffer
      for command in ['inoremap', 'nnoremap']
        execute command .. ' <buffer> <silent> <CR> <Cmd>call caskk#binding#SubmitRegistrationWindow(' .. arguments .. ', v:false)<CR>'
        execute command .. ' <buffer> <silent> <Esc> <Cmd>call caskk#binding#SubmitRegistrationWindow(' .. arguments .. ', v:true)<CR>'
      endfor
      execute 'augroup ' .. window.event_group
      autocmd!
      augroup END
      execute 'autocmd ' .. window.event_group .. ' BufWipeout <buffer=' .. window.buffer .. '> call caskk#binding#SubmitRegistrationWindow(' .. arguments .. ', v:true)'
      for number in [window.window, window.origin_window]
        execute 'autocmd ' .. window.event_group .. ' WinClosed ' .. number .. ' call caskk#binding#SubmitRegistrationWindow(' .. arguments .. ', v:true)'
      endfor
      this._split_registration_open = true
    catch
      const reason = v:exception
      if this._registration_window isnot null_object
        this.SubmitRegistrationWindow(this._registration_window.buffer, true)
      elseif this._editor isnot null_object
        this._editor.PrepareRegistrationResume()
        if mode(1) =~# '^i'
          this._editor.ResumeRegistration()
        else
          this.QueueRegistrationResult()
        endif
      endif
      throw 'caskk: cannot open registration window: ' .. reason
    endtry
  enddef

  def SubmitRegistrationWindow(child: number, cancel: bool)
    const window = this._registration_window
    if window is null_object || window.buffer != child || this._window_closing
      return
    endif
    if bufnr('%') == child && bufloaded(child) && mode(1) =~# '^i'
        && win_id2win(window.window) > 0
        && has_key(bindings, string(child)) && bindings[string(child)]._annotation.active
        && bindings[string(child)].HandleAnnotation(cancel ? '<Esc>' : '<CR>')
      return
    endif
    if cancel
      this._window_result = null_object
    else
      if bufnr('%') != child
        throw 'caskk: registration input buffer is not current'
      endif
      if has_key(bindings, string(child))
        bindings[string(child)].Leave()
      endif
      const text = join(getbufline(child, 1, '$'), "\n")
      const candidate = registration_text.Parse(text)
      if candidate.text == ''
        window.Message('登録語を入力してください  [Enter:登録 Esc:取消]')
        return
      endif
      this._window_result = candidate
    endif
    this._window_closing = true
    feedkeys("\<Cmd>call caskk#binding#ReturnRegistrationWindow(" .. this._buffer
      .. ', ' .. child .. ")\<CR>", 'in')
  enddef

  def ReturnRegistrationWindow(child: number)
    const window = this._registration_window
    if window is null_object || window.buffer != child || !this._window_closing
      return
    endif
    const candidate = this._window_result
    var returned = false
    try
      if exists('#' .. window.event_group)
        execute 'autocmd! ' .. window.event_group
        execute 'augroup! ' .. window.event_group
      endif
      if has_key(bindings, string(child))
        # Cancellation must not implicitly commit the child's current candidate.
        bindings[string(child)].Forget()
      endif
      returned = window.Close()
    finally
      this._registration_window = null_object
      this._window_result = null_object
      this._window_closing = false
      remove(registration_owners, string(this._buffer))
    endtry
    if this._editor is null_object
      this._split_registration_open = false
      return
    endif
    if !returned || !this._enabled
      this._split_registration_open = false
      this._editor.Abandon()
      this._editor = null_object
      return
    endif
    try
      this.QueueRegistrationResult(candidate)
    catch
      this._split_registration_open = false
      const reason = v:exception
      this._editor.Abandon()
      this._editor = null_object
      throw reason
    endtry
  enddef

  def CompleteRegistration(text: string, annotations: list<string> = [])
    const previous_revision = this._preferences.Revision()
    try
      this._CompleteRegistrationInternal(text, annotations)
    finally
      this._SaveChangedUserState(previous_revision)
    endtry
  enddef

  def _CompleteRegistrationInternal(text: string, annotations: list<string>)
    this._CheckTarget()
    if this._editor is null_object
      throw 'caskk: no current dictionary registration request'
    endif
    this._Record([this._editor.Register(dictionary.Candidate.new(text, annotations))])
    if !this._enabled && this._reconversion_record isnot null_object
      this._CloseReconversion()
    endif
  enddef

  def SuspendRegistration()
    this._CheckTarget()
    if this._editor is null_object
      throw 'caskk: no current dictionary registration request'
    endif
    this._editor.SuspendRegistration()
  enddef

  def ResumeRegistration()
    this._CheckTarget()
    if this._editor is null_object
      throw 'caskk: no suspended dictionary registration'
    endif
    this._editor.ResumeRegistration()
  enddef

  def _ClearRegistrationReply()
    if this._registration_window is null_object
      this._split_registration_open = false
    endif
    this._registration_reply = null_object
    this._registration_ticket = 0
  enddef

  # A null candidate cancels registration. User text never enters the key queue.
  def QueueRegistrationResult(candidate: dictionary.Candidate = null_object)
    this._CheckTarget()
    if this._registration_ticket != 0
      throw 'caskk: registration result is already queued'
    endif
    if this._editor is null_object
      throw 'caskk: no suspended dictionary registration'
    endif
    if candidate isnot null_object && candidate.text == ''
      throw 'caskk: registered candidate text must not be empty'
    endif
    this._editor.PrepareRegistrationResume()
    this._registration_reply = candidate is null_object ? null_object
      : dictionary.Candidate.new(candidate.text, candidate.annotations, candidate.has_plain_source ? 1 : 0)
    next_registration_ticket += 1
    this._registration_ticket = next_registration_ticket
    feedkeys("\<Cmd>call caskk#binding#ResumeRegistrationResult(" .. this._buffer
      .. ', ' .. this._registration_ticket .. ")\<CR>", 'in')
  enddef

  def ResumeQueuedRegistration(ticket: number)
    if ticket == 0 || ticket != this._registration_ticket
      return
    endif
    try
      if this._editor is null_object
        throw 'caskk: no suspended dictionary registration'
      endif
      const prefix = this._editor.PrepareRegistrationResume()
      if prefix == ''
        this.ApplyQueuedRegistration(ticket)
      else
        feedkeys(prefix .. "\<Cmd>call caskk#binding#ApplyRegistrationResult(" .. this._buffer
          .. ', ' .. ticket .. ")\<CR>", 'in')
      endif
    catch
      const reason = v:exception
      this._ClearRegistrationReply()
      throw reason
    endtry
  enddef

  def ApplyQueuedRegistration(ticket: number)
    if ticket == 0 || ticket != this._registration_ticket
      return
    endif
    const candidate = this._registration_reply
    try
      this.ResumeRegistration()
      if candidate is null_object
        this.CancelRegistration()
      else
        this.CompleteRegistration(candidate.text, candidate.annotations)
      endif
    finally
      this._ClearRegistrationReply()
      if this._disable_after_registration
        this._disable_after_registration = false
        this.Disable(true)
      endif
    endtry
  enddef

  def CancelRegistration()
    this._CheckTarget()
    if this._editor is null_object
      throw 'caskk: no current dictionary registration request'
    endif
    this._Record([this._editor.CancelRegistration()])
    if !this._enabled && this._reconversion_record isnot null_object
      if this.HasActiveReconversion()
        this._InstallReconversionActionMappings()
      else
        this._CloseReconversion()
      endif
    endif
  enddef
endclass

var bindings: dict<Binding> = {}
var reconversion_owners: dict<Binding> = {}
var next_registration_ticket: number = 0
var registration_owners: dict<Binding> = {}

export def OpenRegistration(prefill: bool = true)
  const owner = RequireCurrentBinding()
  owner.Observe(() => owner.OpenRegistrationWindow(prefill))
enddef

export def Reconvert(): bool
  const id = string(bufnr('%'))
  if has_key(reconversion_owners, id)
    if reconversion_owners[id].HasActiveReconversion()
      return false
    endif
    return reconversion_owners[id].Reconvert()
  endif
  return has_key(bindings, id) ? bindings[id].Reconvert() : false
enddef

export def SubmitRegistrationWindow(parent: number, child: number, cancel: bool)
  if has_key(registration_owners, string(parent))
    registration_owners[string(parent)].SubmitRegistrationWindow(child, cancel)
  endif
enddef

export def ReturnRegistrationWindow(parent: number, child: number)
  if has_key(registration_owners, string(parent))
    const owner = registration_owners[string(parent)]
    owner.Observe(() => owner.ReturnRegistrationWindow(child))
  endif
enddef

# Queued commands carry only the target buffer and this reply's generation.
export def ResumeRegistrationResult(number: number, ticket: number)
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.ResumeQueuedRegistration(ticket))
  endif
enddef

export def ApplyRegistrationResult(number: number, ticket: number)
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.ApplyQueuedRegistration(ticket))
  endif
enddef

def RequireCurrentBinding(): Binding
  const id = string(bufnr('%'))
  const owner = get(bindings, id, get(reconversion_owners, id, null_object))
  if owner is null_object || (!has_key(bindings, id) && owner.GetRegistrationRequest() is null_object)
    throw 'caskk: no current dictionary registration request'
  endif
  return owner
enddef

export def GetRegistrationRequest(): registration.Request
  const id = string(bufnr('%'))
  const owner = get(bindings, id, get(reconversion_owners, id, null_object))
  return owner is null_object ? null_object : owner.GetRegistrationRequest()
enddef

export def CompleteRegistration(text: string, annotations: list<string> = [])
  const owner = RequireCurrentBinding()
  owner.Observe(() => owner.CompleteRegistration(text, annotations))
enddef

export def CancelRegistration()
  const owner = RequireCurrentBinding()
  owner.Observe(() => owner.CancelRegistration())
enddef

export def Enable(Initialize: func(), compiled: scheme.CompiledScheme, sticky_key: string = '', actions: dict<string> = {},
    entries: dict<dictionary.Entry> = {}, preferences: user_state.State = null_object,
    registration_auto: bool = false, small_tsu_okuri_as_t: bool = true, keyboard_layout: string = '',
    keyboard_layout_overrides: dict<string> = {}, persist_input_mode: bool = false,
    register_mode_conversions: bool = true, dictionary_index: dict_index.Database = null_object,
    keep_preedit_on_backspace: bool = true, affix_key: string = '')
  const id = string(bufnr('%'))
  if has_key(bindings, id)
    const current = bindings[id]
    current.Observe(() => current.EnablePublic(Initialize))
  else
    const previous_owner: Binding = get(reconversion_owners, id, null_object)
    if previous_owner isnot null_object
        && (previous_owner.HasActiveReconversion() || previous_owner.GetRegistrationRequest() isnot null_object)
      previous_owner.RestoreReconversionMappings()
      previous_owner.Observe(() => previous_owner.EnablePublic(Initialize))
      return
    endif
    const history = previous_owner is null_object ? null_object : previous_owner.GetReconversionHistory()
    const current = Binding.new(compiled, sticky_key, entries, preferences, actions, '', registration_auto,
      small_tsu_okuri_as_t, keyboard_layout, keyboard_layout_overrides, persist_input_mode,
      register_mode_conversions, dictionary_index, history, keep_preedit_on_backspace, affix_key)
    if previous_owner isnot null_object
      current.RestoreInputMode(previous_owner)
    endif
    current.Observe(() => current.EnablePublic(Initialize))
  endif
enddef

export def Disable()
  const id = string(bufnr('%'))
  if has_key(bindings, id)
    const owner = bindings[id]
    owner.Observe(() => owner.Disable())
  endif
enddef

# Configuration changes invalidate every buffer-local binding. Visit each
# target buffer so Disable() can close its editor and restore its mappings.
export def DisableAll()
  const original_window = win_getid()
  const original_buffer = bufnr('%')
  var numbers = mapnew(keys(bindings), (_, id) => str2nr(id))
  sort(numbers, 'n')
  try
    for number in numbers
      const id = string(number)
      if !has_key(bindings, id)
        continue
      endif
      if bufnr('%') != number
        const windows = win_findbuf(number)
        if !empty(windows)
          if !win_gotoid(windows[0])
            throw 'caskk: cannot visit an enabled buffer'
          endif
        else
          execute 'noautocmd keepalt hide buffer ' .. number
        endif
      endif
      if has_key(bindings, id)
        const owner = bindings[id]
        owner.Observe(() => owner.Disable(true))
      endif
    endfor
  finally
    if win_gotoid(original_window)
      if bufnr('%') != original_buffer && bufexists(original_buffer)
        execute 'noautocmd keepalt hide buffer ' .. original_buffer
      endif
    elseif bufexists(original_buffer)
      execute 'noautocmd keepalt hide buffer ' .. original_buffer
    endif
  endtry
enddef

export def GetStatus(): dict<any>
  return bindings[string(bufnr('%'))].GetStatus()
enddef

export def IsEnabled(): bool
  return has_key(bindings, string(bufnr('%'))) && bindings[string(bufnr('%'))].IsEnabled()
enddef

def MoveModePopup(number: number)
  if has_key(bindings, string(number))
    bindings[string(number)].MoveModePopup()
  endif
enddef

def Leave(number: number, leaving_window: bool = false)
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.Leave(false, leaving_window))
  endif
enddef

def Forget(number: number)
  if has_key(bindings, string(number))
    bindings[string(number)].Forget()
  endif
enddef

export def ReconversionInput(number: number, key: string)
  if has_key(reconversion_owners, string(number))
    const owner = reconversion_owners[string(number)]
    owner.Observe(() => owner.ReconversionInput(key))
  endif
enddef

export def CancelReconversion(number: number)
  if has_key(reconversion_owners, string(number))
    const owner = reconversion_owners[string(number)]
    owner.Observe(() => owner.CancelReconversion())
  endif
enddef

export def ForgetReconversion(number: number)
  const id = string(number)
  if has_key(reconversion_owners, id)
    reconversion_owners[id].ForgetReconversion()
    remove(reconversion_owners, id)
  endif
enddef

def Dispatch(number: number, key: string)
  if has_key(reconversion_owners, string(number))
      && reconversion_owners[string(number)].HasActiveReconversion()
      && has_key(bindings, string(number))
      && reconversion_owners[string(number)] isnot bindings[string(number)]
    const owner = reconversion_owners[string(number)]
    owner.Observe(() => owner.CancelReconversion())
  endif
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.Dispatch(key))
  endif
enddef

export def PasteInline(number: number)
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.PasteInline())
  endif
enddef

# InsertCharPre is text-locked. Suppress native insertion and queue the same
# semantic input before the remaining typeahead, without editing in the event.
def BeforeReconversionCharacter(number: number)
  if has_key(reconversion_owners, string(number))
    reconversion_owners[string(number)].BeforeReconversionCharacter()
  endif
enddef

def BeforeCharacter(number: number)
  if !has_key(bindings, string(number)) || char2nr(v:char) < 0x80
    return
  endif
  # Vim can deliver a replayed function key through InsertCharPre.
  if bindings[string(number)].IsReplayingNativeAffixKey()
    return
  endif
  const text = v:char
  v:char = ''
  var queued = ''
  for key in split(text, '\zs')
    queued ..= "\<Cmd>call caskk#binding#DispatchInput(" .. number .. ', ' .. string(key) .. ")\<CR>"
  endfor
  feedkeys(queued, 'in')
enddef

# Native queued commands need a fully qualified autoload entry point.
export def DispatchInput(number: number, key: string)
  Dispatch(number, key)
enddef

def OnInsertEnter(number: number)
  if has_key(bindings, string(number))
    feedkeys("\<Cmd>call caskk#binding#EnterAfterInsertEnter(" .. number .. ")\<CR>", 'in')
  endif
enddef

export def EnterAfterInsertEnter(number: number)
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.EnterOnInsertEnter())
  endif
enddef

export def EnterReconversion(number: number)
  const id = string(number)
  if has_key(reconversion_owners, id)
    feedkeys("\<Cmd>call caskk#binding#EnterReconversionNow(" .. number .. ")\<CR>", 'in')
  endif
enddef

export def EnterReconversionNow(number: number)
  const id = string(number)
  if has_key(reconversion_owners, id)
    const owner = reconversion_owners[id]
    owner.Observe(() => owner.EnterOnInsertEnter())
  endif
enddef

export def ResumeAfterNativeInput(number: number)
  if has_key(bindings, string(number))
    const owner = bindings[string(number)]
    owner.Observe(() => owner.ResumeAfterNativeInput())
  endif
enddef

export def ReinstallActionMapping(number: number, key: string)
  if has_key(bindings, string(number))
    bindings[string(number)].ReinstallActionMapping(key)
  endif
enddef

def ResizeCandidateList()
  const id = string(bufnr('%'))
  const owner = get(bindings, id, get(reconversion_owners, id, null_object))
  if owner isnot null_object
    owner.ResizeCandidateList()
  endif
enddef

augroup caskk_input
  autocmd VimResized * ResizeCandidateList()
augroup END

augroup caskk_reconversion
augroup END

augroup caskk_reconversion_history
augroup END
