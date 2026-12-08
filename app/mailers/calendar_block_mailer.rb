class CalendarBlockMailer < ApplicationMailer
  def cancelled_by_staff(block)
    intro = if block.cancelled?
              'A trainer cancelled your reservation. That time is free.'
            else
              'A trainer changed your reservation.'
            end
    compose(block, 'Your equipment reservation was changed', intro)
  end

  def cancelled_for_maintenance(block)
    compose(block, 'Your equipment reservation was cancelled',
            'Maintenance is scheduled during your reservation, so the reservation was cancelled.')
  end

  def out_of_service(block)
    compose(block, 'Equipment you reserved is out of service',
            'Your reservation is still on the calendar. The equipment cannot be used until it is back in service.')
  end

  def access_revoked(block)
    compose(block, 'Your equipment reservation was cancelled',
            'Your reservation was cancelled because you no longer have access to this equipment.')
  end

  private

  def compose(block, subject, intro)
    @block = block
    @calendar = block.resource_calendar
    @intro = intro
    @site_config = SiteConfig.current
    @when = "#{@block.starts_at.in_time_zone.strftime('%b %-d, %-I:%M %p')}–#{@block.ends_at.in_time_zone.strftime('%-I:%M %p')}"
    mail(to: EmailTestMode.recipient_for(block.user.email), subject: subject_for(subject), template_name: 'notice')
  end

  def subject_for(text)
    "[#{@site_config&.organization_name || 'EventManager'}] #{text}"
  end
end
