class RsvpHostMailer < ApplicationMailer
  def rsvp_activity(user, rsvp, action)
    @user = user
    @rsvp = rsvp
    @action = action
    @occurrence = rsvp.event_occurrence
    @event = @occurrence.event
    @site_config = SiteConfig.current
    @test_mode = EmailTestMode.test_mode?
    @counts = {
      confirmed: @occurrence.rsvps.confirmed.count,
      waitlisted: @occurrence.rsvps.waitlisted.count
    }
    @preferences_url = edit_user_registration_url
    @activity_line = activity_line
    mail(to: EmailTestMode.recipient_for(user.email), subject: subject)
  end

  private

  def activity_line
    name = @rsvp.display_name
    title = @event.title
    case @action.to_s
    when 'waitlisted' then "#{name} joined the wait list for #{title}."
    when 'cancelled' then "#{name} cancelled their RSVP for #{title}."
    when 'filled' then "#{title} is now full. #{name} took the last spot."
    else "#{name} is confirmed for #{title}."
    end
  end

  def subject
    org = @site_config&.organization_name || 'EventManager'
    return "[#{org}] #{@event.title} is full" if @action.to_s == 'filled'

    "[#{org}] RSVP update for #{@event.title}"
  end
end
