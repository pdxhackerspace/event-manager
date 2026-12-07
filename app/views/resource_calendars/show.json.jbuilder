json.blocks @blocks do |block|
  json.id block.id
  json.kind block.kind
  json.starts_at block.starts_at.utc.iso8601
  json.ends_at block.ends_at.utc.iso8601
  json.label block.display_name_for(current_user)
  visible_note = block.note_for(current_user)
  json.note visible_note if visible_note.present?
end

json.unavailable @unavailable do |occurrence|
  json.id occurrence.id
  json.title occurrence.event.title
  json.starts_at occurrence.occurs_at.utc.iso8601
  finish = occurrence.occurs_at + occurrence.duration.to_i.minutes
  json.ends_at finish.utc.iso8601
end
