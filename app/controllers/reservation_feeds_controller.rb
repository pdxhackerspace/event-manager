class ReservationFeedsController < ApplicationController
  def show
    user = User.find_by(reservation_feed_token: params.expect(:token))
    return head :not_found if user.nil?

    builder = IcalBuilder.new(host: request.host,
                              organization_name: @site_config&.organization_name,
                              name: 'Your equipment reservations',
                              publish: true)
    reservations_for(user).each do |block|
      builder.add_block(block, viewer: user, summary: "#{block.resource_calendar.name}: #{block.display_name_for(user)}")
    end

    respond_to do |format|
      format.ics { render plain: builder.to_ical, content_type: 'text/calendar' }
    end
  end

  private

  def reservations_for(user)
    user.calendar_blocks.active.reservations
        .where('ends_at > ?', Time.current)
        .includes(:user, :resource_calendar)
        .order(:starts_at)
  end
end
