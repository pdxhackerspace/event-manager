json.blocks @blocks do |block|
  json.id block.id
  json.kind block.kind
  json.starts_at block.starts_at.utc.iso8601
  json.ends_at block.ends_at.utc.iso8601
  json.label block.display_name_for(current_user)
  visible_note = block.note_for(current_user)
  json.note visible_note if visible_note.present?
end
