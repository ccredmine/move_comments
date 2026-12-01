# frozen_string_literal: true
require 'redmine'
require_relative 'lib/move_comments_hooks'
require_relative 'lib/move_comments_view_hooks'

Redmine::Plugin.register :redmine_move_comments do
  name 'Redmine Move Comments plugin'
  author 'Leander Kretschmer'
  description 'Redmine move comments plugin'
  version '0.2.1'
  requires_redmine version_or_higher: '6.0.0'
  url 'https://github.com/ccredmine/move_comments'
  author_url 'https://github.com/leanderkretschmer'

  settings default: {
    'show_user_tickets'      => '0',
    'enable_ticket_search'   => '0',
    'show_owned_tickets'     => '0',
    'show_commented_tickets' => '1',
    'show_project_info'      => '0',
    'redirect_after_move'    => '0'
  }, partial: 'settings/move_comments_settings'
end

# Die Routen der Ticket-Suche stehen in config/routes.rb (Q10, Q24).
