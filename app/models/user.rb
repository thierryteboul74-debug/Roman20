class User < ApplicationRecord
  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable

  has_many :users_books, dependent: :destroy
  has_many :books, through: :users_books
  has_many :chats, dependent: :destroy
  has_many :deletion_requests, dependent: :destroy
  has_many :notifications, dependent: :destroy


  validates :email, presence: true, uniqueness: true
end
