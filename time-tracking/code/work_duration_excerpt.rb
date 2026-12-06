# Excerpt from app/models/work_duration.rb and app/models/concerns/has_times.rb (Piccolo).
# Shared for portfolio review; see NOTICE.md. Trimmed to the time-calculation pipeline.

class WorkDuration < ApplicationRecord
  include HasTimes

  belongs_to :user
  has_many :breaks, dependent: :destroy, autosave: true, inverse_of: :work_duration
  has_many :work_duration_allocations, dependent: :destroy
  has_many :work_categories, through: :work_duration_allocations

  #--- CALLBACKS -------------------------------------------------------------------------------------------------------

  # Every change to the times or breaks goes through this one pipeline before validation, so the stored durations
  # always match what gets validated and saved
  before_validation :handle_times, unless: :marked_for_destruction?

  def handle_times
    set_times_from_strings # set clock in and clock out times from user time inputs
    normalize_clock_times # 'HH:MM' for this record and its breaks
    correct_am_pm_mix_up # if the clock out time is before clock in time, flip whichever one was just changed
    apply_total_break_duration # user set the total break time directly, so adjust the breaks to match
    apply_net_duration_parts # user set the net duration directly, so derive the clock out time from it
    end_breaks_at_clock_out # clocking out ends any break still in progress
    calculate_duration_from_times # final raw/net durations from the times and breaks
  end

  #--- CLOCKING --------------------------------------------------------------------------------------------------------

  def auto_clock_out!
    update(auto_clocked_out: true) if clock_out!
  end

  # @return [Boolean, nil]
  def clock_out!
    return unless currently_clocked_in?

    self.end_time = current_clock_time
    save
  end

  # @return [Boolean, nil]
  def clock_in!
    return if currently_clocked_in?

    now = current_clock_time
    if not_started?
      self.start_time = now
    else
      # Clocking back in, so add a break for the time they were clocked out. If they had set their clock out time to
      # later in the day, we can't know how long they were actually out, so no break.
      breaks.build(start_time: end_time, end_time: now) if end_time < now
      self.end_time = nil
      self.raw_duration_seconds = nil
      self.net_duration_seconds = nil
    end
    save
  end

  #--- PIPELINE STEPS --------------------------------------------------------------------------------------------------

  # This is the user setting the total break minutes directly. Extends the first finished break, or creates one if
  # there aren't any. Shortening takes time off the latest breaks first and removes any that hit zero.
  def apply_total_break_duration
    return if @total_break_duration.nil? || @total_break_duration.negative?

    seconds_to_change = (@total_break_duration - total_break_duration_minutes) * 60
    @total_break_duration = nil
    return if seconds_to_change.zero?

    finished_breaks = active_breaks.reject(&:in_progress?)
    if seconds_to_change.positive?
      if finished_breaks.any?
        finished_breaks.first.adjust_end_time_by(seconds_to_change)
      else
        build_standard_break(seconds_to_change / 60)
      end
      return
    end

    finished_breaks.reverse_each do |brk|
      break if seconds_to_change.zero?

      cut = [brk.duration_from_times, -seconds_to_change].min
      brk.adjust_end_time_by(-cut)
      seconds_to_change += cut
      brk.mark_for_destruction if brk.duration_from_times.zero?
    end
  end

  def end_breaks_at_clock_out
    return if end_time.blank?

    active_breaks.select(&:in_progress?).each do |brk|
      brk.end_time = [brk.start_time, end_time].max
      brk.normalize_times
    end
  end

  # This is the user setting NET hours/minutes directly
  # Combine `net_duration_hours` + `net_duration_minutes` into `net_duration_seconds`
  # so the controller can just permit the two fields separately and the model persists seconds.
  def apply_net_duration_parts
    return unless defined?(@net_duration_hours_component) || defined?(@net_duration_minutes_component)
    if @net_duration_hours_component&.to_i&.negative? || @net_duration_minutes_component&.to_i&.negative?
      errors.add(:base, 'time components cannot be negative')
    end

    hours_component = @net_duration_hours_component&.to_i || net_duration_hours_component || 0
    minutes_component = @net_duration_minutes_component&.to_i || net_duration_minutes_component || 0
    minutes_component = [[minutes_component, 0].max, 59].min

    calculated_net_duration_seconds = (hours_component * 3600) + (minutes_component * 60)
    # We are *setting* the net duration here, so the start/end times will be adjusted accordingly based on this + breaks
    self.net_duration_seconds = calculated_net_duration_seconds
    set_times_from_duration(calculated_net_duration_seconds)

    # remove any auto clocked out flag since this is only done manually
    self.auto_clocked_out = false
  end

  # Breaks that will still exist after saving
  # @return [Array<Break>]
  def active_breaks
    breaks.reject(&:marked_for_destruction?)
  end

  # ... remaining helpers omitted ...
end

module HasTimes
  # @param duration [ActiveSupport::Duration]
  # @return [String]
  def shift_clock_time(clock_time, duration)
    hours, minutes = clock_time.split(':').map(&:to_i)
    total_minutes = ((hours * 60) + minutes + (duration.to_i / 60)) % (24 * 60)
    format('%<hours>02d:%<minutes>02d', hours: total_minutes / 60, minutes: total_minutes % 60)
  end

  # Clock times never cross midnight, so an end time before the start time means AM/PM got mixed up.
  # Flips the time that was just changed (the end time, if both were), only if that puts the times back in order.
  def correct_am_pm_mix_up
    return if start_time.blank? || end_time.blank? || end_time >= start_time

    if end_time_changed?
      flipped_end_time = shift_clock_time(end_time, 12.hours)
      self.end_time = flipped_end_time if end_time < NOON && flipped_end_time >= start_time
    elsif start_time_changed? && start_time >= NOON && shift_clock_time(start_time, -12.hours) <= end_time
      self.start_time = shift_clock_time(start_time, -12.hours)
    end
  end
end
